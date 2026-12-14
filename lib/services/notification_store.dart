import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_notification.dart';
import 'forfait_reminder_inbox.dart';

/// Persiste l'historique des notifications et le compteur de badge,
/// scopés par numéro de téléphone pour éviter le mélange entre comptes.
class NotificationStore extends ChangeNotifier {
  static const int _maxStored = 50;

  static final NotificationStore _instance = NotificationStore._internal();
  factory NotificationStore() => _instance;
  NotificationStore._internal();

  String _phoneNumber = '';
  List<AppNotification> _notifications = [];
  int _badgeCount = 0;

  // Clés dynamiques selon le numéro connecté
  String get _keyNotifications => 'notif_history_$_phoneNumber';
  String get _keyBadgeCount => 'notif_badge_count_$_phoneNumber';

  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  int get badgeCount => _badgeCount;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  /// Appelé à chaque connexion/déconnexion pour charger les notifs du bon compte.
  Future<void> switchUser(String phoneNumber) async {
    _phoneNumber = phoneNumber;
    _notifications = [];
    _badgeCount = 0;
    if (phoneNumber.isNotEmpty) {
      await load();
      await catchUp();
    } else {
      notifyListeners();
    }
  }

  /// Récupère ce qui est arrivé sans que l'app le sache : les pushes reçus en
  /// arrière-plan et les rappels de forfait partis. À appeler quand l'app
  /// revient. Ne lève jamais.
  Future<void> catchUp() async {
    try {
      await _processPendingQueue();
    } catch (e) {
      debugPrint('⚠️ NotificationStore: file en attente illisible: $e');
    }
    await syncForfaitReminders();
  }

  /// Traite les notifications reçues hors app (background handler isolate).
  Future<void> _processPendingQueue() async {
    if (_phoneNumber.isEmpty) return;
    const kPendingQueue = 'notif_pending_queue';
    final prefs = await SharedPreferences.getInstance();
    // La file est écrite par un autre isolate : sans relire le disque, la copie
    // en mémoire de celui-ci ne la voit pas.
    await prefs.reload();
    final raw = prefs.getStringList(kPendingQueue) ?? [];
    if (raw.isEmpty) return;

    // Vider la file avant de traiter (évite les doublons en cas de crash)
    await prefs.remove(kPendingQueue);

    for (final item in raw) {
      try {
        final map = jsonDecode(item) as Map<String, dynamic>;
        final data = Map<String, dynamic>.from(map['data'] as Map? ?? {});
        final type = data['type'] as String?;
        final notif = AppNotification(
          id: map['id'] as String? ??
              '${DateTime.now().millisecondsSinceEpoch}_${raw.indexOf(item)}',
          title: map['title'] as String? ?? '',
          body: map['body'] as String? ?? '',
          channel: AppNotification.channelFromType(type),
          receivedAt: DateTime.tryParse(map['receivedAt'] as String? ?? '') ??
              DateTime.now(),
          data: data,
        );
        await add(notif);
      } catch (e) {
        debugPrint('⚠️ NotificationStore: erreur traitement pending: $e');
      }
    }
  }

  Future<void> load() async {
    if (_phoneNumber.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_keyNotifications) ?? [];
    _notifications = raw
        .map((s) {
          try {
            return AppNotification.fromJsonString(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<AppNotification>()
        .toList()
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    _badgeCount = prefs.getInt(_keyBadgeCount) ?? 0;
    notifyListeners();
  }

  Future<void> add(AppNotification notif) async {
    if (_phoneNumber.isEmpty) return;
    // Une même notification FCM arrive par deux chemins : la file d'attente du
    // background handler et le tap qui réveille l'app. L'id stable (messageId)
    // évite de la stocker et de la compter deux fois.
    if (_notifications.any((n) => n.id == notif.id)) return;
    _notifications.insert(0, notif);
    // Un message mis en file en arrière-plan peut être plus ancien que d'autres
    // déjà là.
    _notifications.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    if (_notifications.length > _maxStored) {
      _notifications = _notifications.sublist(0, _maxStored);
    }
    _badgeCount++;
    await _persist();
    notifyListeners();
  }

  /// Ajoute à l'historique les rappels d'expiration dont l'heure est passée
  /// (voir [ForfaitReminderInbox]). Une seule ligne par forfait : le rappel
  /// suivant la remplace, la remonte et la redonne à lire. À appeler quand l'app
  /// revient : rien ne la prévient au départ d'un rappel. Ne lève jamais.
  Future<void> syncForfaitReminders({DateTime? now}) async {
    final phone = _phoneNumber;
    if (phone.isEmpty) return;
    try {
      final due = await ForfaitReminderInbox.takeDue(phone, now: now);
      if (due.isEmpty || phone != _phoneNumber) return;

      for (final r in due) {
        final index = _notifications.indexWhere((n) => n.id == r.key);
        var alreadyCounted = false;
        if (index >= 0) {
          alreadyCounted = !_notifications[index].isRead;
          _notifications.removeAt(index);
        }
        _notifications.add(
          AppNotification(
            id: r.key,
            title: r.title,
            body: r.body,
            channel: NotificationChannel.forfait,
            receivedAt: r.at,
            data: const {'type': AppNotification.forfaitExpiryType},
          ),
        );
        if (!alreadyCounted) _badgeCount++;
      }

      // Un rappel peut être plus ancien que des notifications déjà reçues.
      _notifications.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
      if (_notifications.length > _maxStored) {
        _notifications = _notifications.sublist(0, _maxStored);
      }
      await _persist();
      notifyListeners();
    } catch (e) {
      debugPrint('⚠️ NotificationStore: rappels de forfait: $e');
    }
  }

  Future<void> markAllRead() async {
    for (final n in _notifications) {
      n.isRead = true;
    }
    _badgeCount = 0;
    await _persist();
    notifyListeners();
  }

  Future<void> markRead(String id) async {
    final notif = _notifications.firstWhere(
      (n) => n.id == id,
      orElse: () => _notifications.first,
    );
    if (!notif.isRead) {
      notif.isRead = true;
      if (_badgeCount > 0) _badgeCount--;
      await _persist();
      notifyListeners();
    }
  }

  Future<void> clearAll() async {
    _notifications.clear();
    _badgeCount = 0;
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    if (_phoneNumber.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _keyNotifications,
      _notifications.map((n) => n.toJsonString()).toList(),
    );
    await prefs.setInt(_keyBadgeCount, _badgeCount);
  }
}
