import 'package:dtservices/firebase/notification_service.dart';
import 'package:dtservices/providers/auth_provider.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = '25377000000';
const _token = 'tok-1234567890';

/// Met l'app en arrière-plan comme si c'était [ago] plus tôt.
Future<void> _leaveApp(Duration ago) async {
  UserSession.clock = () => DateTime.now().subtract(ago);
  await UserSession.appPaused();
  UserSession.clock = DateTime.now;
}

Future<void> _logIn() async {
  SharedPreferences.setMockInitialValues({});
  await UserSession.clearSession();
  await UserSession.createSession(_phone, sessionToken: _token, hasPin: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(_logIn);
  tearDown(() => UserSession.clock = DateTime.now);

  group('processus resté en mémoire', () {
    test('retour après plus de 5 min : la session est expirée', () async {
      await _leaveApp(const Duration(minutes: 6));

      await UserSession.appResumed();

      expect(await UserSession.isAuthenticated(), isFalse);
      expect(await UserSession.getSessionToken(), isNull);
      expect(await UserSession.getPhoneNumber(), isNull);
    });

    test('retour sous 5 min : la session est gardée', () async {
      await _leaveApp(const Duration(minutes: 4));

      await UserSession.appResumed();

      expect(await UserSession.isAuthenticated(), isTrue);
      expect(await UserSession.getSessionToken(), _token);
    });

    test(
      '« resumed » sans passage en arrière-plan (Face ID, volet) : une session '
      'ouverte depuis longtemps reste ouverte',
      () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          'last_activity_time',
          DateTime.now()
              .subtract(const Duration(minutes: 20))
              .millisecondsSinceEpoch,
        );

        await UserSession.appResumed();

        expect(await UserSession.isAuthenticated(), isTrue);
        expect(await UserSession.getSessionToken(), _token);
      },
    );

    test('un second départ sans retour ne relance pas le délai', () async {
      await _leaveApp(const Duration(minutes: 6));
      await _leaveApp(Duration.zero);

      await UserSession.appResumed();

      expect(await UserSession.isAuthenticated(), isFalse);
    });

    test('AuthProvider signale l’expiration, pour renvoyer à la connexion', () {
      return http.runWithClient(
        () async {
          SharedPreferences.setMockInitialValues({});
          await UserSession.clearSession();
          final auth = AuthProvider();
          // Laisse finir le nettoyage de démarrage lancé par le constructeur.
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(await auth.loginWithPin(_phone, '1234'), isTrue);

          await _leaveApp(const Duration(minutes: 6));
          await auth.appResumed();

          expect(auth.sessionExpiredWhileAway, isTrue);
          expect(auth.isAuthenticated, isFalse);
        },
        () => MockClient(
          (_) async => http.Response(
            '{"status":"success","data":{"session_token":"$_token"}}',
            200,
          ),
        ),
      );
    });
  });

  group('toucher d’une notification', () {
    Future<void> tapNotification(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: NotificationService.navigatorKey,
          home: const Text('écran affiché'),
        ),
      );
      await NotificationService().openFromTap(
        (_) => const Text('écran visé'),
        home: (_) => const Text('accueil'),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('session valide : l’écran visé s’ouvre', (tester) async {
      await tapNotification(tester);

      expect(find.text('écran visé'), findsOneWidget);
    });

    testWidgets('sans session : on ne bouge pas', (tester) async {
      await UserSession.clearSession();

      await tapNotification(tester);

      expect(find.text('écran affiché'), findsOneWidget);
      expect(find.text('écran visé'), findsNothing);
    });

    testWidgets(
      'session expirée en arrière-plan, avant même le « resumed » : on ne '
      'bouge pas',
      (tester) async {
        await _leaveApp(const Duration(minutes: 6));

        await tapNotification(tester);

        expect(find.text('écran affiché'), findsOneWidget);
        expect(find.text('écran visé'), findsNothing);
      },
    );
  });
}
