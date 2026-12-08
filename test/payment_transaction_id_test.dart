import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/exceptions/topup_exception.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/models/forfait.dart';
import 'package:dtservices/models/refill_models.dart';
import 'package:dtservices/models/topup_balance.dart';
import 'package:dtservices/providers/auth_provider.dart';
import 'package:dtservices/providers/balance_provider.dart';
import 'package:dtservices/providers/transaction_provider.dart';
import 'package:dtservices/screens/achat_forfait/forfait_confirmation_screen.dart';
import 'package:dtservices/screens/refill/refill_code_screen.dart';
import 'package:dtservices/screens/topup/packages/topup_package_confirmation_screen.dart';
import 'package:dtservices/screens/topup/recharge/topup_recharge_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_confirmation_screen.dart';
import 'package:dtservices/services/biometric_auth_service.dart';
import 'package:dtservices/services/purchase_offer_service.dart';
import 'package:dtservices/services/refill_service.dart';
import 'package:dtservices/services/topup_api_service.dart';
import 'package:dtservices/services/transfer_credit_service.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:dtservices/utils/payment_attempt.dart';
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

/// Le serveur ne débite qu'une fois un `transaction_id` : l'app doit en envoyer
/// un avec chaque paiement, et **garder le même** tant qu'elle ne sait pas ce
/// que le paiement est devenu.

/// Corps des paiements reçus par le serveur.
final _payments = <Map<String, dynamic>>[];
late Future<http.Response> Function() _answer;

/// Un seul client pour tout le fichier : `TopUpApi.instance` garde le premier.
final _server = MockClient((request) async {
  final path = request.url.path;
  if (request.method == 'POST' &&
      (path.contains('/air/') || path.contains('/topup/'))) {
    _payments.add(jsonDecode(request.body) as Map<String, dynamic>);
  }
  return _answer();
});

Future<T> _withServer<T>(Future<T> Function() body) =>
    http.runWithClient(body, () => _server);

http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<http.Response> _cut() async =>
    throw http.ClientException('Connection closed');
Future<http.Response> _duplicate() async =>
    _json({'erreur': 'Doublon', 'message': 'Doublon'}, 409);
Future<http.Response> _refusal() async =>
    _json({'erreur': 'Refusé', 'message': 'Refusé'}, 400);
Future<http.Response> _pending() async =>
    _json({'status': 'pending', 'erreur': 'En cours'}, 503);

const _debited =
    'Le transfert n’a pas été confirmé. Le montant a été débité : vérifiez '
    'votre solde et contactez le service client avant de réessayer.';
Future<http.Response> _unconfirmed() async =>
    _json({'rembourse': false, 'erreur': _debited}, 502);

/// Ce que le service a compris de la réponse.
Future<String> _outcome(Future<Object?> Function() call) async {
  try {
    final result = await call();
    if (result is Map && result['outcomeUnknown'] == true) return 'inconnue';
    if (result is Map && result['success'] == false) return 'refus';
    return 'réussite';
  } on PurchaseFailed {
    return 'refus';
  } on RefillException catch (e) {
    return e.isOutcomeUnknown ? 'inconnue' : 'refus';
  } on TopUpException catch (e) {
    return e.isOutcomeUnknown ? 'inconnue' : 'refus';
  } catch (_) {
    return 'inconnue';
  }
}

const _id = 'dtapptest1';

final _services = <String, Future<Object?> Function()>{
  'transfert':
      () => TransferService().transferCredit(
        senderMsisdn: '25377000000',
        receiverMsisdn: '25377111111',
        amount: 500,
        transactionId: _id,
      ),
  'achat': () => PurchaseOfferService.purchaseOffer(10, transactionId: _id),
  'achat cadeau':
      () => PurchaseOfferService.purchaseOfferGift(
        '77111111',
        10,
        transactionId: _id,
      ),
  'recharge par code':
      () => RefillService.processRefillCode(
        phoneNumber: '77000000',
        voucherCode: '123456789012',
        transactionId: _id,
      ),
  'recharge cadeau':
      () => RefillService.processGiftRefill(
        payerMsisdn: '77000000',
        beneficiaryMsisdn: '77111111',
        voucherCode: '123456789012',
        transactionId: _id,
      ),
  'recharge du fixe':
      () => TopUpApiService().rechargeAccount(
        msisdn: '77000000',
        isdn: '21000000',
        amount: 500,
        transactionId: _id,
      ),
  'pack du fixe':
      () => TopUpApiService().subscribePackage(
        msisdn: '77000000',
        isdn: '21000000',
        packageCode: 'PACK',
        transactionId: _id,
      ),
};

class _FakeBalanceProvider extends BalanceProvider {
  @override
  double get solde => 100000;
}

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
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = const Size(412, 915) * 2.0;
  addTearDown(tester.view.reset);

  // Créé avant la session : à sa création, AuthProvider termine celle qu'il
  // trouve sur le disque.
  final auth = AuthProvider();
  await tester.pump(const Duration(milliseconds: 100));
  await UserSession.createSession('25377000000', sessionToken: 'tok');

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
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

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

typedef _Screen =
    ({Widget Function() build, Future<void> Function(WidgetTester) confirm});

final _screens = <String, _Screen>{
  'transfert': (
    build:
        () => const TransferConfirmationScreen(
          phoneNumber: '77000000',
          recipient: '77111111',
          amount: 500,
          transferFee: 0,
        ),
    confirm: (tester) => _tap(tester, find.text('Confirmer')),
  ),
  'achat de forfait': (
    build:
        () => ForfaitConfirmationScreen(
          forfait: Forfait(
            id: 10,
            nom: 'Essai',
            prix: 500,
            validite: '1 jour',
            type: 'data',
            code: 'E',
          ),
          phoneNumber: '25377000000',
          soldeActuel: 10000,
        ),
    confirm: (tester) => _tap(tester, find.byIcon(Icons.payment_rounded)),
  ),
  'recharge par code': (
    build: () => const RefillCodeScreen(phoneNumber: '77000000'),
    confirm: (tester) async {
      // Retaper le code efface l'erreur précédente et réactive le bouton.
      await tester.enterText(find.byType(TextFormField), '');
      await tester.enterText(find.byType(TextFormField), '123456789012');
      await tester.pumpAndSettle();
      await _tap(tester, find.text(_l10n.confirmRefill));
    },
  ),
  'recharge du fixe': (
    build:
        () => const TopUpRechargeScreen(
          fixedNumber: '21000000',
          mobileNumber: '77000000',
          soldeActuel: 100000,
        ),
    confirm: (tester) async {
      await tester.enterText(find.byType(TextFormField).first, '500');
      await _tap(tester, find.text(_l10n.performRecharge));
    },
  ),
  'pack du fixe': (
    build:
        () => TopUpPackageConfirmationScreen(
          package: TopUpPackage.fromJson({
            'package_code': 'PACK',
            'price': 500,
          }),
          fixedNumber: '21000000',
          mobileNumber: '77000000',
          soldeActuel: 10000,
          packageType: 4,
        ),
    confirm: (tester) => _tap(tester, find.text(_l10n.confirmPurchaseAction)),
  ),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UserSession.clearSession();
    BiometricAuthService.localAuthForTest = _AcceptingLocalAuth();
    _payments.clear();
    pendingResendDelay = Duration.zero;
  });

  test('un identifiant reste le même tant que le paiement est le même', () {
    final attempt = PaymentAttempt();
    final first = attempt.idFor('a');

    expect(first, matches(r'^dtapp[a-z0-9]+$'));
    expect(attempt.idFor('a'), first);
    expect(attempt.idFor('b'), isNot(first), reason: 'autre paiement');

    final second = attempt.idFor('b');
    attempt.settle();
    expect(attempt.idFor('b'), isNot(second), reason: 'issue connue');
  });

  group('chaque service', () {
    setUp(() => UserSession.createSession('25377000000', sessionToken: 'tok'));

    for (final service in _services.entries) {
      test('${service.key} : envoie le transaction_id', () async {
        _answer = _refusal;

        await _withServer(() => _outcome(service.value));

        expect(_payments.single['transaction_id'], _id);
      });

      test('${service.key} : « en cours » ou 503, issue inconnue', () async {
        for (final answer in <Future<http.Response> Function()>[
          () async => _json({'status': 'pending', 'success': true}, 200),
          _pending,
          () async => _json({'message': 'Indisponible'}, 503),
        ]) {
          _answer = answer;

          expect(await _withServer(() => _outcome(service.value)), 'inconnue');
        }
      });

      test('${service.key} : un doublon (409) est un refus', () async {
        _answer = _duplicate;

        expect(await _withServer(() => _outcome(service.value)), 'refus');
      });

      test('${service.key} : « en cours », redemande avec le même '
          'identifiant et lit le résultat', () async {
        var calls = 0;
        _answer = () => ++calls < 3 ? _pending() : _refusal();

        expect(await _withServer(() => _outcome(service.value)), 'refus');
        expect(
          [for (final p in _payments) p['transaction_id']],
          [_id, _id, _id],
        );
      });

      test('${service.key} : toujours « en cours », renvois limités', () async {
        _answer = _pending;

        expect(await _withServer(() => _outcome(service.value)), 'inconnue');
        expect(_payments, hasLength(1 + maxPendingResends));
      });

      test('${service.key} : sans « pending », un seul envoi', () async {
        for (final answer in [
          _cut,
          _duplicate,
          _unconfirmed,
          () async => _json({'statut': 'pending'}, 503),
        ]) {
          _payments.clear();
          _answer = answer;

          await _withServer(() => _outcome(service.value));

          expect(_payments, hasLength(1));
        }
      });
    }

    test('montant débité et non rendu : jamais un refus', () async {
      for (final status in [200, 400, 500, 502]) {
        _answer =
            () async => _json({'rembourse': false, 'erreur': _debited}, status);

        for (final name in ['transfert', 'achat', 'achat cadeau']) {
          expect(
            await _withServer(() => _outcome(_services[name]!)),
            'inconnue',
            reason: '$name, HTTP $status',
          );
        }
      }
    });

    test('les montants partent en entiers', () async {
      _answer = _refusal;

      for (final name in ['transfert', 'recharge du fixe']) {
        _payments.clear();
        await _withServer(() => _outcome(_services[name]!));

        expect(_payments.single['amount'], isA<int>(), reason: name);
      }
    });

    test('recharge par code refusée par AIR en 500 : reste un refus', () async {
      _answer =
          () async => _json({'message_reponse': 'Code déjà utilisé'}, 500);

      expect(
        await _withServer(() => _outcome(_services['recharge par code']!)),
        'refus',
      );
    });
  });

  group('502 « montant débité » : le motif du serveur', () {
    for (final name in ['transfert', 'achat de forfait']) {
      testWidgets('$name : affiché 10 s, identifiant gardé', (tester) async {
        final screen = _screens[name]!;
        await _withServer(() async {
          await _pumpScreen(tester, screen.build());
          _answer = _unconfirmed;
          await screen.confirm(tester);

          await tester.pump(const Duration(seconds: 8));
          await tester.pumpAndSettle();
          expect(find.text(_debited), findsOneWidget);
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpAndSettle();
          expect(find.text(_debited), findsNothing);

          await screen.confirm(tester);
          await tester.pump(const Duration(seconds: 11));
          await tester.pumpAndSettle();
        });

        expect(_payments, hasLength(2));
        expect(_payments[1]['transaction_id'], _payments[0]['transaction_id']);
      });
    }
  });

  group('chaque écran de paiement', () {
    for (final screen in _screens.entries) {
      testWidgets(
        '${screen.key} : même identifiant après une coupure ou un doublon, '
        'nouveau après un refus',
        (tester) async {
          await _withServer(() async {
            await _pumpScreen(tester, screen.value.build());
            for (final answer in [_cut, _duplicate, _refusal, _cut]) {
              _answer = answer;
              await screen.value.confirm(tester);
              // Laisse le bandeau se fermer.
              await tester.pump(const Duration(seconds: 11));
              await tester.pumpAndSettle();
            }
          });

          final ids = [for (final p in _payments) p['transaction_id']];
          expect(ids, hasLength(4));
          expect(ids[0], matches(r'^dtapp[a-z0-9]+$'));
          expect(ids[1], ids[0], reason: 'relance après une coupure');
          expect(ids[2], ids[0], reason: 'relance après un doublon');
          expect(ids[3], isNot(ids[0]), reason: 'après un refus');
        },
      );
    }
  });
}
