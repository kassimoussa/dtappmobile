import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/models/forfait.dart';
import 'package:dtservices/providers/auth_provider.dart';
import 'package:dtservices/providers/balance_provider.dart';
import 'package:dtservices/providers/transaction_provider.dart';
import 'package:dtservices/screens/achat_forfait/forfait_confirmation_screen.dart';
import 'package:dtservices/screens/achat_forfait/forfait_success_screen.dart';
import 'package:dtservices/screens/refill/refill_code_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_confirmation_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_success_screen.dart';
import 'package:dtservices/services/biometric_auth_service.dart';
import 'package:dtservices/services/recipient_name_cache.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Les reçus (écran de succès et reçu à partager) suivent les écrans de
/// confirmation : « Montant total », pas de solde, le nom du destinataire sur
/// sa propre ligne quand il y en avait un.

final _fr = lookupAppLocalizations(const Locale('fr'));
final _en = lookupAppLocalizations(const Locale('en'));
final _at = DateTime(2026, 12, 15, 14, 30);

final _forfait = Forfait(
  id: 1,
  nom: 'Forfait Express',
  data: '1 Go',
  prix: 200,
  validite: '24h',
  type: 'internet',
  code: '*100#',
);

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

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader =
        FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'));
    await loader.load();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RecipientNameCache.clear();
    await UserSession.clearSession();
    await UserSession.createSession('25377000000', sessionToken: 'tok-a');
    BiometricAuthService.localAuthForTest = _AcceptingLocalAuth();
  });

  group('texte du reçu', () {
    String transfer(AppLocalizations l10n, {String? name}) =>
        TransferSuccessScreen.receiptFor(
          l10n,
          phoneNumber: '77000000',
          recipient: '77166677',
          recipientName: name,
          amount: 500,
          transferFee: 25,
          at: _at,
        ).toText(l10n);

    test('transfert : le nom sur sa ligne, juste après le numéro', () {
      expect(
        transfer(_fr, name: 'Fatouma H.'),
        'Reçu DJIBTEL\n'
        'Transfert de crédit\n'
        '\n'
        'De : +253 77000000\n'
        'Vers : +253 77166677\n'
        'Nom : Fatouma H.\n'
        'Montant transféré : 500 DJF\n'
        'Frais de transfert : 25 DJF\n'
        'Montant total : 525 DJF\n'
        'Date : 15/12/2026 14:30',
      );
    });

    test('transfert sans nom : aucune ligne « Nom »', () {
      final text = transfer(_fr);

      expect(text, isNot(contains('Nom')));
      expect(text, contains('Montant total : 525 DJF'));
      expect(text, isNot(contains('Total à débiter')));
    });

    test('un reçu ne porte jamais de solde', () {
      expect(transfer(_fr, name: 'Fatouma H.'), isNot(contains('olde')));
      expect(transfer(_en, name: 'Fatouma H.'), isNot(contains('alance')));
    });

    test('transfert en anglais', () {
      final text = transfer(_en, name: 'Fatouma H.');

      expect(text, contains('To: +253 77166677\nName: Fatouma H.\n'));
      expect(text, contains('Total Amount: 525 DJF'));
    });

    test('forfait : le nom sur sa ligne, juste après le numéro', () {
      String forfait(String? name) => ForfaitSuccessScreen.receiptFor(
        _fr,
        forfait: _forfait,
        phoneNumber: '77166677',
        recipientName: name,
        at: _at,
      ).toText(_fr);

      expect(
        forfait('Fatouma H.'),
        contains('Numéro destinataire : +253 77166677\nNom : Fatouma H.\nPrix'),
      );
      expect(forfait(null), isNot(contains('Nom')));
      expect(forfait('Fatouma H.'), isNot(contains('olde')));
    });

    test('recharge : le nom sur sa ligne, juste après le numéro', () {
      String refill(String? name) => RefillCodeScreen.receiptFor(
        _fr,
        phoneNumber: '77166677',
        recipientName: name,
        amount: 1000,
        at: _at,
      ).toText(_fr);

      expect(
        refill('Fatouma H.'),
        contains('Vers : +253 77166677\nNom : Fatouma H.\nMontant rechargé'),
      );
      expect(refill(null), isNot(contains('Nom')));
    });
  });

  group('écrans de succès', () {
    Future<void> pump(WidgetTester tester, Widget screen) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Inter'),
          locale: const Locale('fr'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ),
      );
      // L'animation d'entrée finit ; le retour automatique à l'accueil
      // (5 s) n'a pas encore eu lieu.
      await tester.pump(const Duration(seconds: 2));
    }

    /// Le nom a sa ligne : son libellé est à sa hauteur, et elle est sous celle
    /// du numéro.
    void expectNameRowBelow(WidgetTester tester, String numberText) {
      expect(find.text('Nom'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Nom')).dy,
        closeTo(tester.getTopLeft(find.text('Fatouma H.')).dy, 3),
      );
      expect(
        tester.getTopLeft(find.text('Fatouma H.')).dy -
            tester.getBottomLeft(find.text(numberText)).dy,
        greaterThan(5),
      );
    }

    testWidgets('transfert : « Montant total », sans solde', (tester) async {
      await pump(
        tester,
        const TransferSuccessScreen(
          phoneNumber: '77000000',
          recipient: '77166677',
          amount: 500,
          transferFee: 25,
        ),
      );

      expect(find.text('Montant total'), findsOneWidget);
      expect(find.text('525 DJF'), findsOneWidget);
      expect(find.text('Total à débiter'), findsNothing);
      expect(find.textContaining('olde'), findsNothing);
      expect(find.text('Frais de transfert'), findsOneWidget);
      expect(find.text('Nom'), findsNothing);
    });

    testWidgets('transfert : le nom sur sa ligne sous le numéro', (
      tester,
    ) async {
      await pump(
        tester,
        const TransferSuccessScreen(
          phoneNumber: '77000000',
          recipient: '77166677',
          amount: 500,
          transferFee: 25,
          recipientName: 'Fatouma H.',
        ),
      );

      expectNameRowBelow(tester, '+253 77166677');
    });

    testWidgets('forfait : le nom sur sa ligne sous le numéro', (tester) async {
      await pump(
        tester,
        ForfaitSuccessScreen(
          forfait: _forfait,
          phoneNumber: '77166677',
          ancienSolde: 8880,
          recipientName: 'Fatouma H.',
        ),
      );

      expectNameRowBelow(tester, '77166677');
    });

    testWidgets('forfait sans nom : aucune ligne « Nom »', (tester) async {
      await pump(
        tester,
        ForfaitSuccessScreen(
          forfait: _forfait,
          phoneNumber: '77166677',
          ancienSolde: 8880,
        ),
      );

      expect(find.text('Nom'), findsNothing);
    });

    testWidgets('un nom très long passe à la ligne, sans déborder', (
      tester,
    ) async {
      const longName =
          'Mohamed Abdillahi Houssein Ahmed Ali Omar Abdourahman Farah';

      await pump(
        tester,
        const TransferSuccessScreen(
          phoneNumber: '77000000',
          recipient: '77166677',
          amount: 500,
          transferFee: 25,
          recipientName: longName,
        ),
      );
      expect(find.text(longName), findsOneWidget);

      await pump(
        tester,
        ForfaitSuccessScreen(
          forfait: _forfait,
          phoneNumber: '77166677',
          ancienSolde: 8880,
          recipientName: longName,
        ),
      );
      expect(find.text(longName), findsOneWidget);
    });
  });

  group('du paiement au reçu', () {
    final asked = <String>[];
    final shared = <Map<dynamic, dynamic>>[];

    setUp(() {
      asked.clear();
      shared.clear();
    });

    /// Serveur simulé : le nom du destinataire, puis `payment` pour le
    /// paiement. Tout le reste : 404.
    Future<http.Response> Function(http.Request) server({
      required String paymentPath,
      required Object paymentBody,
      String? name = 'Fatouma H.',
    }) {
      return (request) async {
        asked.add(request.url.path);
        if (request.url.path.endsWith('/mobile/recipient-name')) {
          return _json({
            'status': 'success',
            'data': {'name': name},
          });
        }
        if (request.url.path.contains(paymentPath)) {
          return _json(paymentBody);
        }
        return _json({}, 404);
      };
    }

    /// Ouvre [screen], laisse le nom arriver, puis joue [interact] : tout se
    /// passe dans la zone du serveur simulé.
    Future<void> run(
      WidgetTester tester,
      Widget screen,
      Future<http.Response> Function(http.Request) serve,
      Future<void> Function() interact,
    ) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      addTearDown(tester.view.reset);
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        shared.add(Map<dynamic, dynamic>.from(call.arguments as Map));
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await http.runWithClient(() async {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => AuthProvider()),
              ChangeNotifierProvider(create: (_) => BalanceProvider()),
              ChangeNotifierProvider(create: (_) => TransactionProvider()),
            ],
            child: MaterialApp(
              theme: ThemeData(fontFamily: 'Inter'),
              locale: const Locale('fr'),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: screen,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await interact();
      }, () => MockClient(serve));
    }

    /// Attend l'écran voulu au lieu de deviner une durée : le temps de la
    /// biométrie, de l'appel et du rafraîchissement du solde.
    Future<void> waitFor(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    /// Touche « Partager le reçu » puis « en texte » ; rend le texte transmis.
    Future<String> shareAsText(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Partager le reçu'));
      await tester.pump();
      await tester.tap(find.text('Partager le reçu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Partager en texte'));
      await tester.pumpAndSettle();
      expect(shared, hasLength(1));
      return shared.single['text'] as String;
    }

    int nameRequests() =>
        asked.where((p) => p.endsWith('/mobile/recipient-name')).length;

    testWidgets('transfert : le nom vu à la confirmation, dans le succès et le '
        'reçu', (tester) async {
      await run(
        tester,
        const TransferConfirmationScreen(
          phoneNumber: '77000000',
          recipient: '77166677',
          amount: 500,
          transferFee: 25,
        ),
        server(
          paymentPath: '/air/transfer-credit',
          paymentBody: {'success': true},
        ),
        () async {
          expect(find.text('Fatouma H.'), findsOneWidget);
          await tester.ensureVisible(find.text('Confirmer'));
          await tester.pump();
          await tester.tap(find.text('Confirmer'));
          await waitFor(tester, find.byType(TransferSuccessScreen));
        },
      );

      expect(find.byType(TransferSuccessScreen), findsOneWidget);
      expect(find.text('Fatouma H.'), findsOneWidget);
      expect(find.text('Montant total'), findsOneWidget);
      final text = await shareAsText(tester);
      expect(text, contains('Vers : +253 77166677\nNom : Fatouma H.\n'));
      expect(text, contains('Montant total : 525 DJF'));
      expect(text, isNot(contains('olde')));
      // Le succès ne refait aucun appel pour le nom.
      expect(nameRequests(), 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('forfait offert : le nom vu à la confirmation, dans le succès '
        'et le reçu', (tester) async {
      await run(
        tester,
        ForfaitConfirmationScreen(
          forfait: _forfait,
          phoneNumber: '77166677',
          soldeActuel: 8880,
        ),
        server(paymentPath: '/air/gift/', paymentBody: {'succes': true}),
        () async {
          expect(find.text('Fatouma H.'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.payment_rounded));
          await waitFor(tester, find.byType(ForfaitSuccessScreen));
        },
      );

      expect(find.byType(ForfaitSuccessScreen), findsOneWidget);
      expect(find.text('Fatouma H.'), findsOneWidget);
      final text = await shareAsText(tester);
      expect(
        text,
        contains('Numéro destinataire : +253 77166677\nNom : Fatouma H.\n'),
      );
      expect(nameRequests(), 1);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('recharge cadeau : le nom vu à l\'écran, dans le reçu', (
      tester,
    ) async {
      await run(
        tester,
        const RefillCodeScreen(phoneNumber: '77166677', isGift: true),
        server(
          paymentPath: '/air/refill/gift',
          paymentBody: {
            'code_reponse': 0,
            'message_reponse': 'ok',
            'balance_evolution': {'increase': 100000},
          },
        ),
        () async {
          expect(find.text('Nom : Fatouma H.'), findsOneWidget);
          await tester.enterText(find.byType(TextFormField), '123456789012');
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Confirmer la recharge'));
          await tester.pump();
          await tester.tap(find.text('Confirmer la recharge'));
          await waitFor(tester, find.text('Partager le reçu'));
        },
      );

      final text = await shareAsText(tester);
      expect(
        text,
        contains('Vers : +253 77166677\nNom : Fatouma H.\nMontant rechargé'),
      );
      expect(nameRequests(), 1);
    });

    testWidgets('recharge pour soi : ni demande de nom ni ligne « Nom »', (
      tester,
    ) async {
      await run(
        tester,
        const RefillCodeScreen(phoneNumber: '77000000'),
        server(
          paymentPath: '/air/refill/voucher',
          paymentBody: {
            'code_reponse': 0,
            'message_reponse': 'ok',
            'balance_evolution': {'increase': 100000},
          },
        ),
        () async {
          await tester.enterText(find.byType(TextFormField), '123456789012');
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Confirmer la recharge'));
          await tester.pump();
          await tester.tap(find.text('Confirmer la recharge'));
          await waitFor(tester, find.text('Partager le reçu'));
        },
      );

      final text = await shareAsText(tester);
      expect(text, isNot(contains('Nom')));
      expect(nameRequests(), 0);
    });
  });
}
