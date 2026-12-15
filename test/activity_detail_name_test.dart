import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/models/activity.dart';
import 'package:dtservices/services/recipient_name_cache.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:dtservices/widgets/activity_detail_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le détail d'une opération de l'historique montre le nom de l'autre personne
/// sur sa propre ligne, quand on le connaît, et le reprend dans le reçu.

Activity _transfer({
  String status = 'success',
  String? beneficiary = '25377000678',
  Map<String, dynamic>? metadata = const {'fee': 25},
}) => Activity(
  transactionNo: '000000000301',
  actionType: 'credit_transfer',
  actionLabel: 'Transfert',
  endpoint: '/transfer',
  status: status,
  amount: -500,
  currency: 'DJF',
  createdAt: DateTime(2026, 12, 15, 20, 34),
  beneficiaryMsisdn: beneficiary,
  metadata: metadata,
);

http.Response _name(Object? name) => http.Response(
  jsonEncode({
    'status': 'success',
    'data': {'name': name},
  }),
  200,
  headers: {'content-type': 'application/json'},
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

  final asked = <String>[];
  final shared = <Map<dynamic, dynamic>>[];

  setUp(() async {
    asked.clear();
    shared.clear();
    SharedPreferences.setMockInitialValues({});
    RecipientNameCache.clear();
    await UserSession.clearSession();
    await UserSession.createSession('25377000000', sessionToken: 'tok-a');
  });

  /// Ouvre le détail de [activity] ; le serveur répond [answer] pour le nom.
  Future<void> open(
    WidgetTester tester,
    Activity activity, {
    Future<http.Response> Function(String number)? answer,
  }) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(375 * 2, 900 * 2);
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

    await http.runWithClient(
      () async {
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
            home: Scaffold(body: ActivityDetailSheet(activity: activity)),
          ),
        );
        await tester.pumpAndSettle();
      },
      () => MockClient((request) {
        final number = (jsonDecode(request.body) as Map)['msisdn'] as String;
        asked.add(number);
        return (answer ?? (_) async => _name('Fatouma H.'))(number);
      }),
    );
  }

  /// La ligne « Nom » est sous celle du numéro, à la hauteur de son libellé.
  void expectNameRowBelow(WidgetTester tester, String numberText) {
    expect(find.text('Nom'), findsOneWidget);
    expect(find.text('Fatouma H.'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Nom')).dy,
      closeTo(tester.getTopLeft(find.text('Fatouma H.')).dy, 3),
    );
    expect(
      tester.getTopLeft(find.text('Fatouma H.')).dy,
      greaterThan(tester.getBottomLeft(find.text(numberText)).dy),
    );
  }

  testWidgets('transfert : le nom sur sa ligne sous le destinataire', (
    tester,
  ) async {
    await open(tester, _transfer());

    expect(asked, ['77000678'], reason: 'un seul appel, numéro à 8 chiffres');
    expectNameRowBelow(tester, '77000678');
    // Le reste du tableau est intact.
    expect(find.text('Destinataire'), findsOneWidget);
    expect(find.text('Frais'), findsOneWidget);
    expect(find.text('Montant total'), findsOneWidget);
  });

  testWidgets('le nom est dans le reçu partagé, juste après le numéro', (
    tester,
  ) async {
    await open(tester, _transfer());

    await tester.ensureVisible(find.text('Partager le reçu'));
    await tester.pump();
    await tester.tap(find.text('Partager le reçu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partager en texte'));
    await tester.pumpAndSettle();

    expect(shared, hasLength(1));
    expect(
      shared.single['text'] as String,
      contains('Destinataire : 77000678\nNom : Fatouma H.\nMontant : 500 DJF'),
    );
  });

  testWidgets('crédit reçu : le nom de l\'expéditeur, sous « De »', (
    tester,
  ) async {
    await open(
      tester,
      Activity(
        transactionNo: '000000000302',
        actionType: 'credit_received',
        actionLabel: 'Crédit reçu',
        endpoint: '/transfer',
        status: 'success',
        amount: 500,
        currency: 'DJF',
        createdAt: DateTime(2026, 12, 15, 20, 35),
        metadata: const {'sender_msisdn': '25377000112'},
      ),
    );

    expect(asked, ['77000112']);
    expectNameRowBelow(tester, '77000112');
  });

  testWidgets('sans nom côté serveur : aucune ligne « Nom »', (tester) async {
    await open(tester, _transfer(), answer: (_) async => _name(null));

    expect(asked, ['77000678']);
    expect(find.text('Nom'), findsNothing);
    expect(find.text('77000678'), findsOneWidget);
  });

  testWidgets('serveur en panne : le détail s\'affiche sans nom', (
    tester,
  ) async {
    await open(
      tester,
      _transfer(),
      answer: (_) async => http.Response('{"status":"error"}', 500),
    );

    expect(find.text('Nom'), findsNothing);
    expect(find.text('000000000301'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ligne fixe : jamais de demande de nom', (tester) async {
    await open(
      tester,
      // Un numéro mobile peut accompagner la ligne fixe : la ligne affichée
      // est « Ligne rechargée », on ne cherche le nom d'aucun abonné.
      _transfer(metadata: const {'fixed_line_number': '21363000'}),
    );

    expect(asked, isEmpty);
    expect(find.text('Nom'), findsNothing);
  });

  testWidgets('sans numéro d\'autre personne : aucune demande', (tester) async {
    await open(tester, _transfer(beneficiary: null));

    expect(asked, isEmpty);
    expect(find.text('Nom'), findsNothing);
  });

  testWidgets('son propre numéro : aucune demande, aucun nom', (tester) async {
    await open(tester, _transfer(beneficiary: '25377000000'));

    expect(asked, isEmpty);
    expect(find.text('Nom'), findsNothing);
  });

  testWidgets('un nom très long passe à la ligne, sans déborder', (
    tester,
  ) async {
    const longName =
        'Mohamed Abdillahi Houssein Ahmed Ali Omar Abdourahman Farah';

    await open(tester, _transfer(), answer: (_) async => _name(longName));

    expect(find.text(longName), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
