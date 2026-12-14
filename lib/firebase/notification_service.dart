import 'dart:convert';
import 'package:dtservices/models/app_notification.dart';
import 'package:dtservices/services/notification_store.dart';
import 'package:dtservices/widgets/in_app_notification_banner.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import '../screens/core/main_screen.dart';
import '../screens/forfaits_actifs/forfaits_actifs_screen.dart';
import '../screens/notifications/notifications_screen.dart';
import '../services/forfait_reminder_planner.dart';
import '../services/user_session.dart';

// ─── Canaux Android ──────────────────────────────────────────────────────────

const _chTransactionsId = 'dtservices_transactions';
const _chPromotionsId = 'dtservices_promotions';
const _chSecurityId = 'dtservices_security';
const _chForfaitExpiryId = 'dtservices_forfait_expiry';

/// Teinte de la petite icône de notification. Doit rester alignée sur
/// `notification_accent` dans android/app/src/main/res/values/colors.xml,
/// sinon les notifs FCM et les notifs locales n'ont pas la même couleur.
const _notificationAccent = Color(0xFFF8C02C);

/// Logo en couleurs affiché à droite de la notification. La petite icône, elle,
/// reste une silhouette d'une seule teinte : Android n'en garde que la forme.
const _notificationLargeIcon = DrawableResourceAndroidBitmap(
  'ic_notification_large',
);

const _chTransactions = AndroidNotificationChannel(
  _chTransactionsId,
  'Transactions',
  description: 'Transferts, recharges et achats',
  importance: Importance.high,
  playSound: true,
  enableVibration: true,
);

const _chPromotions = AndroidNotificationChannel(
  _chPromotionsId,
  'Promotions',
  description: 'Offres et forfaits',
  importance: Importance.defaultImportance,
  playSound: false,
  enableVibration: false,
);

const _chSecurity = AndroidNotificationChannel(
  _chSecurityId,
  'Sécurité',
  description: 'OTP et alertes de sécurité',
  importance: Importance.max,
  playSound: true,
  enableVibration: true,
);

const _chForfaitExpiry = AndroidNotificationChannel(
  _chForfaitExpiryId,
  'Expiration des forfaits',
  description: "Rappels avant l'expiration d'un forfait",
  importance: Importance.high,
  playSound: true,
  enableVibration: true,
);

// ─── Background handler (top-level, obligatoire) ─────────────────────────────

/// Clé SharedPreferences pour les notifs reçues hors app.
const _kPendingQueue = 'notif_pending_queue';

@visibleForTesting
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('📩 Message reçu en arrière-plan : ${message.notification?.title}');
  if (message.notification == null) return;

  // Stocker dans la file d'attente (SharedPreferences lisible depuis un isolate)
  final prefs = await SharedPreferences.getInstance();
  // Cet isolate reste en vie : sans relire le disque, il remettrait dans la file
  // des messages que l'app a déjà traités.
  await prefs.reload();
  final raw = prefs.getStringList(_kPendingQueue) ?? [];
  raw.add(jsonEncode({
    // Id stable de FCM : permet de dédupliquer si l'utilisateur tape la notif,
    // ce qui la fait aussi arriver par onMessageOpenedApp.
    'id': message.messageId,
    'title': message.notification!.title ?? '',
    'body': message.notification!.body ?? '',
    'data': message.data,
    'receivedAt': DateTime.now().toIso8601String(),
  }));
  await prefs.setStringList(_kPendingQueue, raw);
}

// ─────────────────────────────────────────────────────────────────────────────

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  // Lu à l'usage : les tests créent le service sans initialiser Firebase.
  FirebaseMessaging get _fcm => FirebaseMessaging.instance;
  final _localNotifications = FlutterLocalNotificationsPlugin();

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  // ─── Init ─────────────────────────────────────────────────────────────────

  Future<void> initNotifications() async {
    final supported = await _fcm.isSupported();
    if (!supported) {
      debugPrint('⚠️ FCM non supporté sur cet appareil');
      return;
    }

    NotificationSettings settings;
    try {
      settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      debugPrint('🔔 Permission: ${settings.authorizationStatus}');
    } catch (e) {
      debugPrint('⚠️ Impossible de demander la permission FCM: $e');
      return;
    }

    try {
      final token = await _fcm.getToken().timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (kDebugMode) {
        debugPrint('========================================');
        debugPrint('FCM TOKEN: $token');
        debugPrint('========================================');
      }
    } catch (e) {
      debugPrint('⚠️ Token FCM indisponible: $e');
    }

    await _ensureLocalInit();
    await NotificationStore().load();

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    // Foreground → bannière in-app + stockage
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint('📩 Foreground: ${message.notification?.title}');
      if (message.notification != null) {
        _handleIncoming(
          id: message.messageId,
          title: message.notification!.title ?? '',
          body: message.notification!.body ?? '',
          data: message.data,
          foreground: true,
        );
      }
    });

    // Background → tap sur la notif → stocker + écran notifications
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('🔔 Tap depuis arrière-plan: ${message.data}');
      if (message.notification != null) {
        _handleIncoming(
          id: message.messageId,
          title: message.notification!.title ?? '',
          body: message.notification!.body ?? '',
          data: message.data,
          foreground: false,
        );
      }
      _goToNotifications();
    });

    // App fermée → tap sur la notif → stocker + écran notifications
    final initialMessage = await _fcm.getInitialMessage();
    if (initialMessage != null) {
      debugPrint('🚀 Tap depuis app fermée: ${initialMessage.data}');
      if (initialMessage.notification != null) {
        await _handleIncoming(
          id: initialMessage.messageId,
          title: initialMessage.notification!.title ?? '',
          body: initialMessage.notification!.body ?? '',
          data: initialMessage.data,
          foreground: false,
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _goToNotifications();
      });
    }
  }

  // ─── Canaux locaux ────────────────────────────────────────────────────────

  Future<void>? _localInit;

  /// Initialise le plugin une seule fois. Les rappels d'expiration n'ont pas
  /// besoin de FCM : ils passent par ici sans attendre [initNotifications],
  /// qui s'arrête tôt sur un appareil sans services Google.
  Future<void> _ensureLocalInit() {
    return _localInit ??= _initLocalNotifications().catchError((Object e) {
      _localInit = null;
      throw e;
    });
  }

  Future<void> _initLocalNotifications() async {
    // Silhouette blanche sur transparent : Android ne garde que le canal alpha
    // de la petite icône. Un mipmap en couleur donnerait un carré blanc plein.
    const androidSettings =
        AndroidInitializationSettings('@drawable/ic_notification');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    await _localNotifications.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: (details) {
        if (_isForfaitExpiry(details.payload)) {
          _goToForfaits();
        } else {
          _goToNotifications();
        }
      },
    );

    // Créer les canaux Android
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(_chTransactions);
    await androidPlugin?.createNotificationChannel(_chPromotions);
    await androidPlugin?.createNotificationChannel(_chSecurity);
    await androidPlugin?.createNotificationChannel(_chForfaitExpiry);
  }

  bool _isForfaitExpiry(String? payload) {
    if (payload == null || payload.isEmpty) return false;
    try {
      final data = jsonDecode(payload);
      // Le toucher ouvre « Mes forfaits » plutôt que la liste des notifications.
      return data is Map && data['type'] == AppNotification.forfaitExpiryType;
    } catch (_) {
      return false;
    }
  }

  // ─── Réception unifiée ────────────────────────────────────────────────────

  /// [foreground] : affiche la bannière in-app.
  /// [showSystem] : affiche une notification système. À n'activer que pour les
  /// notifications purement locales : quand le message vient de FCM, Android a
  /// déjà affiché la notification tout seul et en réafficher une la duplique.
  Future<void> _handleIncoming({
    String? id,
    required String title,
    required String body,
    required Map<String, dynamic> data,
    bool foreground = false,
    bool showSystem = false,
  }) async {
    final type = data['type'] as String?;
    final channel = AppNotification.channelFromType(type);
    // Bannière in-app affichée AVANT tout await (pas de gap async)
    if (foreground) {
      final overlay = navigatorKey.currentState?.overlay;
      if (overlay != null) {
        InAppNotificationBanner.show(
          overlay: overlay,
          title: title,
          body: body,
          channel: channel,
          onTap: _goToNotifications,
        );
      }
    }

    // Persistance et notif système en async
    final notif = AppNotification(
      id: id ?? DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      body: body,
      channel: channel,
      receivedAt: DateTime.now(),
      data: data,
    );
    await NotificationStore().add(notif);

    if (showSystem) {
      await _showSystemNotification(
        title: title,
        body: body,
        channel: channel,
        data: data,
      );
    }
  }

  Future<void> _showSystemNotification({
    required String title,
    required String body,
    required NotificationChannel channel,
    required Map<String, dynamic> data,
  }) async {
    final badgeCount = NotificationStore().badgeCount;

    final (channelId, importance, priority) = switch (channel) {
      NotificationChannel.transactions => (
          _chTransactionsId,
          Importance.high,
          Priority.high
        ),
      NotificationChannel.security => (
          _chSecurityId,
          Importance.max,
          Priority.max
        ),
      NotificationChannel.promotions => (
          _chPromotionsId,
          Importance.defaultImportance,
          Priority.defaultPriority
        ),
      NotificationChannel.forfait => (
          _chForfaitExpiryId,
          Importance.high,
          Priority.high
        ),
    };

    final androidDetails = AndroidNotificationDetails(
      channelId,
      channel.name,
      importance: importance,
      priority: priority,
      showWhen: true,
      number: badgeCount,
      color: _notificationAccent,
      largeIcon: _notificationLargeIcon,
    );

    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: channel != NotificationChannel.promotions,
        badgeNumber: badgeCount,
      ),
    );

    await _localNotifications.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      notificationDetails,
      payload: jsonEncode(data),
    );
  }

  // ─── Notification solde bas (locale, sans serveur) ────────────────────────

  static const _keyLastLowBalance = 'notif_last_low_balance';

  Future<void> checkAndNotifyLowBalance(double balance,
      {double threshold = 500}) async {
    if (balance >= threshold) return;

    // Ne notifier que si le solde a changé depuis la dernière notif
    final prefs = await SharedPreferences.getInstance();
    final lastNotified = prefs.getDouble(_keyLastLowBalance);
    if (lastNotified == balance) { return; }

    await prefs.setDouble(_keyLastLowBalance, balance);

    const title = 'Solde faible';
    final body =
        'Votre solde est de ${balance.toStringAsFixed(0)} DJF. Pensez à recharger.';
    const data = <String, dynamic>{'type': 'low_balance'};

    // Notification purement locale : Android n'en a affiché aucune de son côté,
    // c'est donc à nous de le faire quand l'app n'est pas au premier plan.
    final hasOverlay = navigatorKey.currentState?.overlay != null;
    await _handleIncoming(
      title: title,
      body: body,
      data: data,
      foreground: hasOverlay,
      showSystem: !hasOverlay,
    );
  }

  // ─── Rappels d'expiration des forfaits (locaux, programmés) ───────────────

  /// Remplace tous les rappels d'expiration en attente par [reminders]. Renvoie
  /// false si la programmation a échoué : l'appelant retentera plus tard.
  ///
  /// Les rappels sont inexacts (`inexactAllowWhileIdle`) : Android peut les
  /// décaler de quelques minutes, sans permission d'alarme exacte.
  Future<bool> replaceForfaitReminders(
    List<({int id, tz.TZDateTime at, String title, String body})> reminders,
  ) async {
    try {
      await _ensureLocalInit();
      await _cancelPendingForfaitReminders();

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _chForfaitExpiryId,
          'Expiration des forfaits',
          importance: Importance.high,
          priority: Priority.high,
          color: _notificationAccent,
          largeIcon: _notificationLargeIcon,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: true,
        ),
      );
      final payload = jsonEncode({'type': AppNotification.forfaitExpiryType});

      for (final r in reminders) {
        await _localNotifications.zonedSchedule(
          r.id,
          r.title,
          r.body,
          r.at,
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: payload,
        );
      }
      return true;
    } catch (e) {
      debugPrint("⚠️ Rappels d'expiration non programmés: $e");
      return false;
    }
  }

  Future<void> cancelForfaitReminders() async {
    try {
      await _ensureLocalInit();
      await _cancelPendingForfaitReminders();
    } catch (e) {
      debugPrint("⚠️ Rappels d'expiration non annulés: $e");
    }
  }

  Future<void> _cancelPendingForfaitReminders() async {
    final pending = await _localNotifications.pendingNotificationRequests();
    for (final p in pending) {
      if (p.id >= ForfaitReminderPlanner.idBase &&
          p.id < ForfaitReminderPlanner.idEnd) {
        await _localNotifications.cancel(p.id);
      }
    }
  }

  void _goToNotifications() =>
      openFromTap((_) => const NotificationsScreen());

  void _goToForfaits() => openFromTap((_) => const ForfaitsActifsScreen());

  /// Toucher d'une notification : ouvre [target] par-dessus l'accueil, seulement
  /// si la session est encore valide. Sinon on ne bouge pas : l'écran de
  /// démarrage, le retour au premier plan (`main.dart`) ou la page déjà affichée
  /// (connexion, OTP) mènent à la connexion.
  @visibleForTesting
  Future<void> openFromTap(
    WidgetBuilder target, {
    WidgetBuilder? home,
  }) async {
    if (!await UserSession.isAuthenticated()) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: home ?? (_) => const MainScreen()),
      (route) => false,
    );
    nav.push(MaterialPageRoute(builder: target));
  }
}
