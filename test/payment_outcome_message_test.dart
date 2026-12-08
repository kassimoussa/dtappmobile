import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/exceptions/topup_exception.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/providers/auth_provider.dart';
import 'package:dtservices/providers/balance_provider.dart';
import 'package:dtservices/providers/transaction_provider.dart';
import 'package:dtservices/screens/topup/recharge/topup_recharge_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_confirmation_screen.dart';
import 'package:dtservices/services/biometric_auth_service.dart';
import 'package:dtservices/services/transfer_credit_service.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Après un paiement qui échoue, l'écran doit dire laquelle des deux choses est
/// arrivée : un refus (avec son motif), ou une issue inconnue (le débit a pu
/// passer). Jamais le texte technique d'une exception.

/// Ce que répond le serveur, choisi par chaque test. Un seul client pour tout le
/// fichier : `TopUpApi.instance` garde le premier qu'il reçoit.
late Future<http.Response> Function() _answer;
final _server = MockClient((_) => _answer());

Future<T> _withServer<T>(Future<T> Function() body) =>
    http.runWithClient(body, () => _server);

http.Response _json(String body, int status) => http.Response(
  body,
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

final _cuts = <String, Future<http.Response> Function()>{
  'connexion coupée':
      () async => throw http.ClientException('Connection closed'),
  'délai dépassé': () async => throw TimeoutException('pas de réponse'),
  'erreur 500': () async => _json('{"erreur":"Server Error"}', 500),
  'page 502 illisible': () async => http.Response('<html>Bad Gateway', 502),
  'réponse 200 illisible': () async => http.Response('<html>', 200),
};

class _FakeBalanceProvider extends BalanceProvider {
  @override
  double get solde => 100000;
}

/// Biométrie toujours acceptée.
class _AcceptingLocalAuth extends Fake implements LocalAuthentication {
  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #authenticate) return Future.value(true);
    return super.noSuchMethod(invocation);
  }
}

final _l10n = lookupAppLocalizations(const Locale('fr'));

Future<void> _pumpScreen(WidgetTester tester, Widget screen) async {
  // La police des tests est plus large que la vraie : on ignore ces seuls
  // débordements.
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = const Size(412, 915) * 2.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider<BalanceProvider>(
          create: (_) => _FakeBalanceProvider(),
        ),
        ChangeNotifierProvider(create: (_) => TransactionProvider()),
      ],
      child: MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            ResponsiveSize.init(context);
            return screen;
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pump();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// Laisse le bandeau se fermer : aucun minuteur ne doit rester.
Future<void> _closeBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 11));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BiometricAuthService.localAuthForTest = _AcceptingLocalAuth();
  });

  group('service de transfert', () {
    Future<Map<String, dynamic>> transfer() => _withServer(
      () => TransferService().transferCredit(
        senderMsisdn: '25377000000',
        receiverMsisdn: '25377111111',
        amount: 500,
        transactionId: 'dtapptest',
      ),
    );

    for (final cut in _cuts.entries) {
      test('${cut.key} : issue inconnue', () async {
        _answer = cut.value;

        expect(await transfer(), {'success': false, 'outcomeUnknown': true});
      });
    }

    test('refus du serveur : son motif', () async {
      _answer = () async => _json('{"erreur":"Solde insuffisant"}', 400);

      final result = await transfer();

      expect(result['error'], 'Solde insuffisant');
      expect(result['outcomeUnknown'], isNull);
    });

    test('200 avec success false : c’est un refus', () async {
      _answer = () async => _json('{"success":false}', 200);

      expect((await transfer())['success'], isFalse);
    });

    test('200 : réussite', () async {
      _answer = () async => _json('{"success":true}', 200);

      expect((await transfer())['success'], isTrue);
    });
  });

  group('exception de la ligne fixe', () {
    TopUpException from(String body, int status) =>
        TopUpException.fromResponse(_json(body, status));

    test('sans réponse ou erreur du serveur : issue inconnue', () {
      expect(TopUpException.timeoutError().isOutcomeUnknown, isTrue);
      expect(TopUpException.networkError('coupé').isOutcomeUnknown, isTrue);
      expect(from('{}', 500).isOutcomeUnknown, isTrue);
      expect(from('<html>', 502).isOutcomeUnknown, isTrue);
    });

    test('refus connu, même avec un code numérique ou un statut 500', () {
      expect(from('{}', 400).isOutcomeUnknown, isFalse);
      expect(from('{"returnCode":"400"}', 500).isOutcomeUnknown, isFalse);
      expect(from('{"returnCode":2}', 500).isOutcomeUnknown, isFalse);
    });
  });

  group('écran de transfert', () {
    Future<void> confirm(WidgetTester tester) => _withServer(() async {
      await _pumpScreen(
        tester,
        const TransferConfirmationScreen(
          phoneNumber: '77000000',
          recipient: '77111111',
          amount: 500,
          transferFee: 0,
        ),
      );
      await _tap(tester, 'Confirmer');
    });

    testWidgets('coupure : dit que le transfert a pu passer', (tester) async {
      _answer = _cuts['connexion coupée']!;

      await confirm(tester);

      expect(find.text(_l10n.transferOutcomeUnknown), findsOneWidget);
      expect(find.textContaining('Exception'), findsNothing);
      await _closeBanner(tester);
      expect(find.text(_l10n.transferOutcomeUnknown), findsNothing);
    });

    testWidgets('refus : affiche le motif', (tester) async {
      _answer = () async => _json('{"erreur":"Solde insuffisant"}', 400);

      await confirm(tester);

      expect(
        find.text(_l10n.transferError('Solde insuffisant')),
        findsOneWidget,
      );
      await _closeBanner(tester);
    });
  });

  group('écran de recharge du fixe', () {
    Future<void> recharge(WidgetTester tester) => _withServer(() async {
      await _pumpScreen(
        tester,
        const TopUpRechargeScreen(
          fixedNumber: '21000000',
          mobileNumber: '77000000',
          soldeActuel: 100000,
        ),
      );
      await tester.enterText(find.byType(TextFormField).first, '500');
      await _tap(tester, _l10n.performRecharge);
    });

    for (final cut in _cuts.entries) {
      testWidgets('${cut.key} : dit que la recharge a pu passer', (
        tester,
      ) async {
        _answer = cut.value;

        await recharge(tester);

        expect(find.text(_l10n.rechargeOutcomeUnknown), findsOneWidget);
        expect(find.textContaining('Exception'), findsNothing);
        await _closeBanner(tester);
      });
    }

    testWidgets('refus : affiche le motif', (tester) async {
      _answer = () async => _json('{"message":"Ligne suspendue"}', 400);

      await recharge(tester);

      expect(find.text('Ligne suspendue'), findsOneWidget);
      await _closeBanner(tester);
    });
  });
}
