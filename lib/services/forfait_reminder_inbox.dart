import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Rappel d'expiration programmé, tel qu'il figurera dans l'écran des
/// notifications une fois son heure passée.
class PlannedReminder {
  /// Compte pour lequel il a été programmé.
  final String phone;

  /// Forfait concerné : les rappels d'un même forfait partagent la clé, et
  /// n'occupent qu'une ligne dans l'écran.
  final String key;

  final DateTime at;
  final String title;
  final String body;

  const PlannedReminder({
    required this.phone,
    required this.key,
    required this.at,
    required this.title,
    required this.body,
  });

  Map<String, dynamic> toJson() => {
    'phone': phone,
    'key': key,
    'at': at.millisecondsSinceEpoch,
    'title': title,
    'body': body,
  };

  factory PlannedReminder.fromJson(Map<String, dynamic> json) =>
      PlannedReminder(
        phone: json['phone'] as String,
        key: json['key'] as String,
        at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
        title: json['title'] as String,
        body: json['body'] as String,
      );
}

/// Les rappels d'expiration sont affichés par le système, sans réveiller l'app :
/// elle ne sait pas quand ils partent. Elle les note donc au moment de les
/// programmer, et les verse dans l'historique des notifications une fois leur
/// heure passée (voir `NotificationStore.syncForfaitReminders`).
///
/// L'app ne sait pas non plus si le téléphone les a affichés (notifications
/// refusées, économiseur de batterie) : la ligne apparaît dans tous les cas.
class ForfaitReminderInbox {
  static const storageKey = 'forfait_reminders_inbox';

  /// Un rappel passé et jamais lu (compte qui ne revient pas) est oublié après
  /// ce délai.
  static const _keepDueFor = Duration(days: 30);

  /// Suit la programmation sur l'appareil, qui ne connaît qu'une liste, tous
  /// comptes confondus : les rappels pas encore partis sont remplacés par
  /// [reminders] ; ceux dont l'heure est passée restent jusqu'à [takeDue].
  static Future<void> replace(
    List<PlannedReminder> reminders, {
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final current = now ?? DateTime.now();
    final oldest = current.subtract(_keepDueFor);
    final sent = _read(
      prefs,
    ).where((r) => !r.at.isAfter(current) && r.at.isAfter(oldest));
    await _write(prefs, [...sent, ...reminders]);
  }

  /// Retire et renvoie les rappels de [phone] dont l'heure est passée, du plus
  /// ancien au plus récent.
  static Future<List<PlannedReminder>> takeDue(
    String phone, {
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final current = now ?? DateTime.now();

    // Lecture et écriture sans `await` entre les deux : deux appels simultanés
    // ne peuvent pas prendre le même rappel.
    final due = <PlannedReminder>[];
    final others = <PlannedReminder>[];
    for (final r in _read(prefs)) {
      (r.phone == phone && !r.at.isAfter(current) ? due : others).add(r);
    }
    if (due.isEmpty) return due;
    await _write(prefs, others);
    return due..sort((a, b) => a.at.compareTo(b.at));
  }

  static List<PlannedReminder> _read(SharedPreferences prefs) {
    final raw = prefs.getStringList(storageKey) ?? const [];
    final reminders = <PlannedReminder>[];
    for (final item in raw) {
      try {
        reminders.add(
          PlannedReminder.fromJson(jsonDecode(item) as Map<String, dynamic>),
        );
      } catch (e) {
        debugPrint('⚠️ Rappel noté illisible: $e');
      }
    }
    return reminders;
  }

  static Future<void> _write(
    SharedPreferences prefs,
    List<PlannedReminder> reminders,
  ) => prefs.setStringList(storageKey, [
    for (final r in reminders) jsonEncode(r.toJson()),
  ]);
}
