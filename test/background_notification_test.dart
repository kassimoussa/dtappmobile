import 'dart:convert';

import 'package:dtservices/firebase/notification_service.dart';
import 'package:dtservices/models/app_notification.dart';
import 'package:dtservices/services/notification_store.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _phone = '25377000000';
const _queue = 'notif_pending_queue';

final _store = NotificationStore();

/// Le disque vu par l'autre isolate : écrire ici ne met pas à jour la copie en
/// mémoire de celui du test, comme sur un téléphone.
SharedPreferencesStorePlatform get _disk =>
    SharedPreferencesStorePlatform.instance;

Future<List<String>> _queuedIds() async {
  final all = await _disk.getAll();
  final raw = all['flutter.$_queue'] as List<Object?>? ?? const [];
  return [
    for (final item in raw)
      (jsonDecode(item! as String) as Map<String, dynamic>)['id'] as String,
  ];
}

/// Ce qu'écrit l'isolate de fond pendant que l'app reste en mémoire.
Future<void> _receivedInBackground(String id, {DateTime? at}) async {
  await _disk.setValue('StringList', 'flutter.$_queue', [
    jsonEncode({
      'id': id,
      'title': 'Transfert reçu',
      'body': '500 DJF',
      'data': {'type': 'credit_transfer'},
      'receivedAt': (at ?? DateTime.now()).toIso8601String(),
    }),
  ]);
}

RemoteMessage _push(String id) => RemoteMessage(
  messageId: id,
  notification: const RemoteNotification(title: 'Titre', body: 'Texte'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _store.switchUser('');
    await _store.switchUser(_phone);
  });

  test("un push reçu en arrière-plan apparaît au retour dans l'app", () async {
    await _receivedInBackground('m1');

    await _store.catchUp();

    expect(_store.notifications.single.id, 'm1');
    expect(
      _store.notifications.single.channel,
      NotificationChannel.transactions,
    );
    expect(_store.badgeCount, 1);
    expect(await _queuedIds(), isEmpty);
  });

  test('sans compte connecté, le message reste en file', () async {
    await _store.switchUser('');
    await _receivedInBackground('m1');

    await _store.catchUp();
    expect(await _queuedIds(), ['m1']);

    await _store.switchUser(_phone);
    expect(_store.notifications.single.id, 'm1');
  });

  test('un message plus ancien se range à sa date', () async {
    final now = DateTime.now();
    await _store.add(
      AppNotification(
        id: 'récent',
        title: '',
        body: '',
        channel: NotificationChannel.promotions,
        receivedAt: now,
        data: const {},
      ),
    );
    await _receivedInBackground(
      'ancien',
      at: now.subtract(const Duration(hours: 1)),
    );

    await _store.catchUp();

    expect(_store.notifications.map((n) => n.id), ['récent', 'ancien']);
  });

  test(
    "l'arrière-plan ne remet pas en file un message que l'app a traité",
    () async {
      await firebaseMessagingBackgroundHandler(_push('m1'));
      expect(await _queuedIds(), ['m1']);

      // L'app a vidé la file : l'isolate de fond ne le sait que par le disque.
      await _disk.remove('flutter.$_queue');
      await firebaseMessagingBackgroundHandler(_push('m2'));

      expect(await _queuedIds(), ['m2']);
    },
  );
}
