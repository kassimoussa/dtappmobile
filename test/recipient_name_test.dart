import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/models/forfait.dart';
import 'package:dtservices/providers/balance_provider.dart';
import 'package:dtservices/providers/transaction_provider.dart';
import 'package:dtservices/screens/achat_forfait/forfait_confirmation_screen.dart';
import 'package:dtservices/screens/refill/refill_code_screen.dart';
import 'package:dtservices/screens/transfer_credit/transfer_confirmation_screen.dart';
import 'package:dtservices/services/recent_recipients_service.dart';
import 'package:dtservices/services/recipient_name_cache.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _owner = '25377000000';

// Un numéro par test : les noms de contacts choisis sont retenus en mémoire
// pour tout le processus.
const _name = 'Aïcha Omar';

/// Serveur simulé : numéros demandés à `/mobile/recipient-name` et réponse à
/// donner. Par défaut « pas de nom », comme un abonné qui n'en a pas.
final _asked = <String>[];
Future<http.Response> Function(String number) _answer =
    (_) async => _nameResponse(null);

http.Response _nameResponse(Object? name) => http.Response(
  jsonEncode({
    'status': 'success',
    'data': {'name': name},
  }),
  200,
  headers: {'content-type': 'application/json'},
);

Future<http.Response> _serve(http.Request request) {
  expect(request.url.path, endsWith('/api/mobile/recipient-name'));
  final number = (jsonDecode(request.body) as Map)['msisdn'] as String;
  _asked.add(number);
  return _answer(number);
}

Future<void> _logIn() async {
  _asked.clear();
  _answer = (_) async => _nameResponse(null);
  RecipientNameCache.clear();
  SharedPreferences.setMockInitialValues({});
  await UserSession.clearSession();
  await UserSession.createSession(_owner, sessionToken: 'tok-a');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Sans la vraie police, les tests mesurent le texte avec des lettres carrées
  // bien plus larges : les lignes débordent à tort.
  setUpAll(() async {
    final loader =
        FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'));
    await loader.load();
  });

  setUp(_logIn);

  group('nom pour un numéro', () {
    test('le contact choisi à l’instant, quelle que soit l’écriture du '
        'numéro', () async {
      RecentRecipientsService.noteContactName('77100001', _name);

      expect(await RecentRecipientsService.nameFor('77100001'), _name);
      expect(await RecentRecipientsService.nameFor('+253 77 10 00 01'), _name);
    });

    test('puis celui retenu avec le destinataire après l’opération', () async {
      RecentRecipientsService.noteContactName('77100002', _name);
      await RecentRecipientsService.record('77100002'); // l'achat a réussi

      // Rien n'est plus en mémoire : le nom vient de la liste du compte.
      expect(await RecentRecipientsService.nameFor('77100002'), _name);
    });

    test('un nom choisi mais jamais utilisé n’est pas écrit sur le '
        'téléphone', () async {
      RecentRecipientsService.noteContactName('77100003', _name);

      await RecentRecipientsService.nameFor('77100003');

      expect(await RecentRecipientsService.load(), isEmpty);
    });

    test('numéro sans nom, ou invalide : rien', () async {
      await RecentRecipientsService.record('77100004'); // saisi à la main

      expect(await RecentRecipientsService.nameFor('77100004'), isNull);
      expect(await RecentRecipientsService.nameFor('77100005'), isNull);
      expect(await RecentRecipientsService.nameFor('12'), isNull);
    });

    test('la liste d’un autre compte ne répond pas', () async {
      RecentRecipientsService.noteContactName('77100006', _name);
      await RecentRecipientsService.record('77100006'); // compte du test

      expect(
        await RecentRecipientsService.nameFor('77100006', owner: '25377999999'),
        isNull,
      );
    });
  });

  group('écrans de confirmation', () {
    Future<void> pump(
      WidgetTester tester,
      Widget screen, {
      bool settle = true,
    }) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      addTearDown(tester.view.reset);

      final app = MultiProvider(
        providers: [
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
      );
      // Le libellé interroge le serveur dès qu'il s'affiche : la requête part
      // dans cette zone, vers le serveur simulé.
      await http.runWithClient(
        () => tester.pumpWidget(app),
        () => MockClient(_serve),
      );
      if (settle) await tester.pumpAndSettle();
    }

    /// Forfait et transfert : le nom a sa propre ligne du tableau, avec son
    /// libellé « Nom » à gauche, franchement sous celle du numéro (séparateur
    /// compris) : il n'est plus collé sous le numéro, dans la même ligne.
    void expectNameOnOwnLine(
      WidgetTester tester,
      String numberText, {
      String name = _name,
    }) {
      final number = find.text(numberText);
      final value = find.text(name);
      expect(value, findsOneWidget);
      expect(find.text('Nom'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Nom')).dy,
        closeTo(tester.getTopLeft(value).dy, 3),
        reason: 'le libellé est à la hauteur du nom',
      );
      expect(
        tester.getTopLeft(value).dy - tester.getBottomLeft(number).dy,
        greaterThan(10),
        reason: 'une ligne à part, pas sous le numéro',
      );
    }

    /// Recharge cadeau : une ligne « Nom : … » sous « Destinataire : … ».
    void expectRefillNameBelow(
      WidgetTester tester,
      String numberText, {
      String name = _name,
    }) {
      final line = find.text('Nom : $name');
      expect(line, findsOneWidget);
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(tester.getBottomLeft(find.text(numberText)).dy - 1),
      );
    }

    final forfait = Forfait(
      id: 1,
      nom: 'Forfait Express',
      data: '1 Go',
      prix: 200,
      validite: '24h',
      type: 'internet',
      code: '*100#',
    );

    ForfaitConfirmationScreen forfaitScreen(String number) =>
        ForfaitConfirmationScreen(
          forfait: forfait,
          phoneNumber: number,
          soldeActuel: 8880,
        );

    TransferConfirmationScreen transferScreen(String number) =>
        TransferConfirmationScreen(
          phoneNumber: _owner,
          recipient: number,
          amount: 500,
          transferFee: 0,
        );

    testWidgets('achat de forfait : le nom sur sa propre ligne', (
      tester,
    ) async {
      RecentRecipientsService.noteContactName('77200001', _name);

      await pump(tester, forfaitScreen('77200001'));

      expectNameOnOwnLine(tester, '77200001');
    });

    testWidgets('achat de forfait : pas de nom, rien de plus', (tester) async {
      await pump(tester, forfaitScreen('77200002'));

      expect(find.text('77200002'), findsOneWidget);
      expect(find.text(_name), findsNothing);
    });

    testWidgets('transfert : le nom sur sa propre ligne', (tester) async {
      RecentRecipientsService.noteContactName('77200003', _name);

      await pump(tester, transferScreen('77200003'));

      expectNameOnOwnLine(tester, '+253 77200003');
    });

    testWidgets('transfert : pas de nom, rien de plus', (tester) async {
      await pump(tester, transferScreen('77200004'));

      expect(find.text('+253 77200004'), findsOneWidget);
      expect(find.text(_name), findsNothing);
    });

    testWidgets('recharge cadeau : le nom sur sa propre ligne', (tester) async {
      RecentRecipientsService.noteContactName('77200005', _name);

      await pump(
        tester,
        const RefillCodeScreen(phoneNumber: '77200005', isGift: true),
      );

      expectRefillNameBelow(tester, 'Destinataire : 77200005');
    });

    // Un débordement fait échouer le test : le nom doit être tronqué.
    const longName =
        'Mohamed Abdillahi Houssein Ahmed Ali Omar Abdourahman Farah';

    testWidgets('un nom très long est tronqué, la ligne ne déborde pas', (
      tester,
    ) async {
      RecentRecipientsService.noteContactName('77200007', longName);

      await pump(tester, forfaitScreen('77200007'));
      expect(find.text(longName), findsOneWidget);

      await pump(tester, transferScreen('77200007'));
      expect(find.text(longName), findsOneWidget);

      await pump(
        tester,
        const RefillCodeScreen(phoneNumber: '77200007', isGift: true),
      );
      expect(find.text('Nom : $longName'), findsOneWidget);
    });

    testWidgets('recharge pour soi : jamais de nom', (tester) async {
      RecentRecipientsService.noteContactName('77200006', _name);

      await pump(tester, const RefillCodeScreen(phoneNumber: '77200006'));

      expect(find.text('Mon numéro : 77200006'), findsOneWidget);
      expect(find.text(_name), findsNothing);
    });

    group('nom donné par le serveur', () {
      testWidgets('achat de forfait : sur sa ligne, une seule requête', (
        tester,
      ) async {
        _answer = (_) async => _nameResponse('Fatouma H.');

        await pump(tester, forfaitScreen('77300001'));

        expect(_asked, ['77300001']);
        expectNameOnOwnLine(tester, '77300001', name: 'Fatouma H.');
      });

      testWidgets('transfert : sur sa ligne, une seule requête', (
        tester,
      ) async {
        _answer = (_) async => _nameResponse('Fatouma H.');

        await pump(tester, transferScreen('77300002'));

        expect(_asked, ['77300002']);
        expectNameOnOwnLine(tester, '+253 77300002', name: 'Fatouma H.');
      });

      testWidgets('recharge cadeau : sur sa ligne, une seule requête', (
        tester,
      ) async {
        _answer = (_) async => _nameResponse('Fatouma H.');

        await pump(
          tester,
          const RefillCodeScreen(phoneNumber: '77300003', isGift: true),
        );

        expect(_asked, ['77300003']);
        expectRefillNameBelow(
          tester,
          'Destinataire : 77300003',
          name: 'Fatouma H.',
        );
      });

      testWidgets('il passe avant le nom du répertoire', (tester) async {
        RecentRecipientsService.noteContactName('77300004', _name);
        _answer = (_) async => _nameResponse('Fatouma H.');

        await pump(tester, forfaitScreen('77300004'));

        expect(find.text('Fatouma H.'), findsOneWidget);
        expect(find.text(_name), findsNothing);
      });

      testWidgets('sans nom côté serveur, le nom du répertoire reste', (
        tester,
      ) async {
        RecentRecipientsService.noteContactName('77300005', _name);

        await pump(tester, forfaitScreen('77300005'));

        expect(_asked, ['77300005']);
        expect(find.text(_name), findsOneWidget);
      });

      testWidgets('serveur en panne : le nom du répertoire, sans erreur', (
        tester,
      ) async {
        RecentRecipientsService.noteContactName('77300006', _name);
        _answer = (_) async => http.Response('{"status":"error"}', 500);

        await pump(tester, transferScreen('77300006'));

        expect(find.text(_name), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('rien ne s\'affiche avant la réponse, puis un seul nom', (
        tester,
      ) async {
        RecentRecipientsService.noteContactName('77300007', _name);
        final reply = Completer<http.Response>();
        _answer = (_) => reply.future;

        await pump(tester, forfaitScreen('77300007'), settle: false);
        await tester.pump(const Duration(seconds: 1));

        expect(find.text(_name), findsNothing, reason: 'pas de nom provisoire');
        expect(find.text('Fatouma H.'), findsNothing);

        reply.complete(_nameResponse('Fatouma H.'));
        await tester.pumpAndSettle();

        expect(find.text('Fatouma H.'), findsOneWidget);
        expect(find.text(_name), findsNothing);
      });

      testWidgets('son propre numéro : aucune requête, aucun nom', (
        tester,
      ) async {
        _answer = (_) async => _nameResponse('Moi M.');

        await pump(tester, forfaitScreen('77000000'));
        await pump(tester, const RefillCodeScreen(phoneNumber: '77000000'));

        expect(_asked, isEmpty);
        expect(find.text('Moi M.'), findsNothing);
      });

      testWidgets('recharge pour soi : aucune requête', (tester) async {
        _answer = (_) async => _nameResponse('Moi M.');

        await pump(tester, const RefillCodeScreen(phoneNumber: '77300008'));

        expect(_asked, isEmpty);
        expect(find.text('Moi M.'), findsNothing);
      });
    });

    group('contenu des tableaux', () {
      TransferConfirmationScreen feeTransfer(String number) =>
          TransferConfirmationScreen(
            phoneNumber: _owner,
            recipient: number,
            amount: 500,
            transferFee: 25,
          );

      testWidgets('transfert : « Frais » sans pourcentage, « Montant total »', (
        tester,
      ) async {
        await pump(tester, feeTransfer('77400001'));

        expect(find.text('Frais'), findsOneWidget);
        expect(find.text('25 DJF'), findsOneWidget);
        expect(find.textContaining('5%'), findsNothing);
        expect(find.text('Montant total'), findsOneWidget);
        expect(find.text('525 DJF'), findsOneWidget);
        expect(find.text('Total à débiter'), findsNothing);
      });

      testWidgets('transfert : ni solde actuel ni solde après transfert', (
        tester,
      ) async {
        await pump(tester, feeTransfer('77400002'));

        expect(find.textContaining('Solde'), findsNothing);
        // Le reste du tableau est intact.
        expect(find.text('Montant'), findsOneWidget);
        expect(find.text('500 DJF'), findsOneWidget);
        expect(find.text('Date'), findsOneWidget);
      });

      testWidgets('forfait : les soldes y sont toujours', (tester) async {
        await pump(tester, forfaitScreen('77400003'));

        expect(find.text('Solde actuel'), findsOneWidget);
        expect(find.text('Nouveau solde'), findsOneWidget);
      });

      testWidgets('sans nom, ni ligne « Nom » ni séparateur de plus', (
        tester,
      ) async {
        // Même écran avec et sans nom : le nom ajoute une ligne et un
        // séparateur, pas deux.
        await pump(tester, forfaitScreen('77400004'));
        final forfaitSans = find.byType(Divider).evaluate().length;
        await pump(tester, feeTransfer('77400004'));
        final transfertSans = find.byType(Divider).evaluate().length;
        expect(find.text('Nom'), findsNothing);

        _answer = (_) async => _nameResponse('Fatouma H.');
        await pump(tester, forfaitScreen('77400005'));
        expect(find.byType(Divider).evaluate().length, forfaitSans + 1);
        await pump(tester, feeTransfer('77400005'));
        expect(find.byType(Divider).evaluate().length, transfertSans + 1);
      });
    });
  });
}
