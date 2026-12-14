import 'package:dtservices/models/app_notification.dart';
import 'package:dtservices/models/forfait_actif2.dart';
import 'package:dtservices/screens/forfaits_actifs/forfaits_actifs_screen.dart';
import 'package:dtservices/screens/notifications/notifications_screen.dart';
import 'package:dtservices/services/forfait_reminder_inbox.dart';
import 'package:dtservices/services/forfait_reminder_service.dart';
import 'package:dtservices/services/notification_store.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = '25377000000';
const _other = '25377111111';

final _store = NotificationStore();

PlannedReminder _reminder(
  DateTime at, {
  String phone = _phone,
  String key = 'forfait_expiry:Median:1',
  String title = 'Votre forfait expire bientôt',
}) => PlannedReminder(
  phone: phone,
  key: key,
  at: at,
  title: title,
  body: 'Median expire le 12/11/2026 15:47.',
);

/// Précis à la milliseconde, comme ce qui est enregistré.
DateTime _fromNow(Duration d) => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().add(d).millisecondsSinceEpoch,
);

/// Note les écrans ouverts, sans avoir à les construire.
class _Pushes extends NavigatorObserver {
  final routes = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.add(route);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UserSession.clearSession();
    await _store.switchUser('');
    await _store.switchUser(_phone);
  });

  group('historique', () {
    test('un rappel apparaît une fois son heure passée, pas avant', () async {
      final at = _fromNow(const Duration(hours: 1));
      await ForfaitReminderInbox.replace([_reminder(at)]);

      await _store.syncForfaitReminders();
      expect(_store.notifications, isEmpty);
      expect(_store.badgeCount, 0);

      final later = at.add(const Duration(minutes: 1));
      await _store.syncForfaitReminders(now: later);
      await _store.syncForfaitReminders(now: later);

      final line = _store.notifications.single;
      expect(line.channel, NotificationChannel.forfait);
      expect(line.receivedAt, at);
      expect(line.isRead, isFalse);
      expect(_store.badgeCount, 1);

      // Conservé avec sa catégorie après rechargement.
      await _store.switchUser(_phone);
      expect(_store.notifications.single.channel, NotificationChannel.forfait);
    });

    test("un forfait n'occupe qu'une ligne, la plus récente", () async {
      final first = _fromNow(const Duration(hours: 1));
      final second = first.add(const Duration(hours: 2));
      final third = second.add(const Duration(hours: 2));
      await ForfaitReminderInbox.replace([
        _reminder(first, title: 'un'),
        _reminder(second, title: 'deux'),
        _reminder(third, title: 'trois'),
      ]);

      await _store.syncForfaitReminders(now: first);
      await _store.syncForfaitReminders(now: second);
      expect(_store.notifications.single.title, 'deux');
      expect(_store.badgeCount, 1, reason: 'la ligne était déjà à lire');

      await _store.markAllRead();
      await _store.syncForfaitReminders(now: third);
      expect(_store.notifications.single.title, 'trois');
      expect(_store.notifications.single.isRead, isFalse);
      expect(_store.badgeCount, 1);
    });

    test('la ligne se range à sa date parmi les autres', () async {
      final at = _fromNow(const Duration(hours: -1));
      await _store.add(
        AppNotification(
          id: 'recharge',
          title: 'Recharge',
          body: '',
          channel: NotificationChannel.transactions,
          receivedAt: _fromNow(const Duration(hours: -2)),
          data: const {},
        ),
      );
      await ForfaitReminderInbox.replace([
        _reminder(at),
      ], now: at.subtract(const Duration(hours: 1)));

      await _store.syncForfaitReminders();

      expect(_store.notifications.map((n) => n.id), [
        'forfait_expiry:Median:1',
        'recharge',
      ]);
    });

    test(
      'reprogrammer annule les rappels à venir et garde ceux déjà partis',
      () async {
        final now = _fromNow(Duration.zero);
        final sent = now.add(const Duration(hours: 1));
        final cancelled = now.add(const Duration(hours: 5));
        await ForfaitReminderInbox.replace([
          _reminder(sent, key: 'parti'),
          _reminder(cancelled, key: 'annulé'),
        ], now: now);

        // Rappel coupé, forfait renouvelé ou déconnexion.
        await ForfaitReminderInbox.replace(
          const [],
          now: now.add(const Duration(hours: 2)),
        );
        await _store.syncForfaitReminders(
          now: now.add(const Duration(days: 1)),
        );

        expect(_store.notifications.map((n) => n.id), ['parti']);
      },
    );

    test('chaque compte ne voit que ses rappels', () async {
      final at = _fromNow(const Duration(hours: -1));
      await ForfaitReminderInbox.replace([
        _reminder(at, key: 'à moi'),
        _reminder(at, phone: _other, key: "à l'autre"),
      ], now: at.subtract(const Duration(hours: 1)));

      // La connexion suffit à les verser dans l'historique.
      await _store.switchUser(_other);
      expect(_store.notifications.map((n) => n.id), ["à l'autre"]);

      await _store.switchUser(_phone);
      expect(_store.notifications.map((n) => n.id), ['à moi']);
    });
  });

  group('synchronisation des forfaits', () {
    final expiresAt = DateTime.now().add(const Duration(days: 3));
    final forfait = ForfaitActif2(
      id: 1,
      offreId: 1,
      nom: 'Median',
      type: 1,
      typeTexte: 'Internet',
      etat: 1,
      etatTexte: 'Actif',
      produitId: 1,
      dateDebut: '01/11/2026 08:00:00',
      dateFin: DateFormat('dd/MM/yyyy HH:mm:ss').format(expiresAt),
      compteurs: const [],
    );
    final afterExpiry = expiresAt.add(const Duration(days: 1));

    setUp(() => UserSession.createSession(_phone, sessionToken: 'tok'));

    test('les rappels programmés arrivent dans les notifications', () async {
      await ForfaitReminderService.sync([forfait]);
      expect(_store.notifications, isEmpty, reason: 'aucun n’est encore parti');

      await _store.syncForfaitReminders(now: afterExpiry);

      expect(_store.notifications.single.body, startsWith('Median expire le '));
    });

    test('après une déconnexion, les rappels à venir sont oubliés', () async {
      await ForfaitReminderService.sync([forfait]);

      await ForfaitReminderService.cancelAll();
      await _store.syncForfaitReminders(now: afterExpiry);

      expect(_store.notifications, isEmpty);
    });

    test('des rappels jamais notés (mise à jour de l’app) demandent une '
        'synchronisation', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'forfait_reminders_last_sync',
        DateTime.now().millisecondsSinceEpoch,
      );
      expect(await ForfaitReminderService.isStale(), isTrue);

      await ForfaitReminderInbox.replace(const []);
      expect(await ForfaitReminderService.isStale(), isFalse);
    });
  });

  group('écran des notifications', () {
    Future<_Pushes> open(WidgetTester tester) async {
      final pushes = _Pushes();
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [pushes],
          home: const NotificationsScreen(),
        ),
      );
      await tester.pumpAndSettle();
      return pushes;
    }

    testWidgets('montre le rappel parti, lu, qui ouvre « Mes forfaits »', (
      tester,
    ) async {
      final at = _fromNow(const Duration(minutes: -5));
      await ForfaitReminderInbox.replace([
        _reminder(at),
      ], now: at.subtract(const Duration(hours: 1)));

      final pushes = await open(tester);

      expect(find.text('Forfait'), findsOneWidget);
      expect(find.text('Median expire le 12/11/2026 15:47.'), findsOneWidget);
      expect(_store.badgeCount, 0);
      expect(_store.notifications.single.isRead, isTrue);

      // Sans reconstruire : « Mes forfaits » appellerait le serveur.
      await tester.tap(find.text('Votre forfait expire bientôt'));
      final route = pushes.routes.last as MaterialPageRoute<dynamic>;
      expect(
        route.builder(tester.element(find.byType(NotificationsScreen))),
        isA<ForfaitsActifsScreen>(),
      );
    });

    testWidgets("les autres notifications n'ouvrent rien", (tester) async {
      await _store.add(
        AppNotification(
          id: 'recharge',
          title: 'Recharge effectuée',
          body: '',
          channel: NotificationChannel.transactions,
          receivedAt: DateTime.now(),
          data: const {},
        ),
      );

      final pushes = await open(tester);
      final before = pushes.routes.length;
      await tester.tap(find.text('Recharge effectuée'));

      expect(pushes.routes, hasLength(before));
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    });
  });
}
