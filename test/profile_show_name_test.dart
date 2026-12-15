import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/screens/user/edit_profile_screen.dart';
import 'package:dtservices/services/profile_cache.dart';
import 'package:dtservices/services/profile_service.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _profile(Map<String, Object?> user) => {'user': user};

http.Response _ok() => http.Response(
  jsonEncode({'status': 'success', 'data': {}}),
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UserSession.clearSession();
    await UserSession.createSession('25377000000', sessionToken: 'tok-a');
  });

  group('ProfileCache.showName', () {
    test('lit le réglage du profil', () {
      expect(ProfileCache.showName(_profile({'show_name': true})), isTrue);
      expect(ProfileCache.showName(_profile({'show_name': false})), isFalse);
    });

    test('accepte 0 et 1 comme un booléen', () {
      expect(ProfileCache.showName(_profile({'show_name': 0})), isFalse);
      expect(ProfileCache.showName(_profile({'show_name': 1})), isTrue);
    });

    test('lit aussi le champ à la racine de data', () {
      expect(ProfileCache.showName({'show_name': false}), isFalse);
      expect(
        ProfileCache.showName({
          'user': {'name': 'Moussa'},
          'show_name': false,
        }),
        isFalse,
      );
    });

    test('vrai par défaut : un profil qui n\'en parle pas ne masque rien', () {
      expect(ProfileCache.showName(null), isTrue);
      expect(ProfileCache.showName(_profile({'name': 'Moussa'})), isTrue);
      expect(ProfileCache.showName(_profile({'show_name': null})), isTrue);
      expect(ProfileCache.showName(_profile({'show_name': 'non'})), isTrue);
    });
  });

  group('ProfileService.updateUserProfile', () {
    Future<Map<String, dynamic>> send({bool? showName}) async {
      late Map<String, dynamic> body;
      final ok = await http.runWithClient(
        () => ProfileService.updateUserProfile(
          name: 'Moussa Ali',
          email: '',
          showName: showName,
        ),
        () => MockClient((request) async {
          expect(request.url.path, endsWith('/api/mobile/update-profile'));
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return _ok();
        }),
      );
      expect(ok, isTrue);
      return body;
    }

    test('sans réglage, show_name n\'est pas envoyé', () async {
      final body = await send();

      expect(body.containsKey('show_name'), isFalse);
      expect(body['name'], 'Moussa Ali');
    });

    test(
      'false est envoyé tel quel, il n\'est pas pris pour « absent »',
      () async {
        expect((await send(showName: false))['show_name'], isFalse);
      },
    );

    test('true est envoyé aussi', () async {
      expect((await send(showName: true))['show_name'], isTrue);
    });
  });

  group('écran de modification du profil', () {
    final sent = <Map<String, dynamic>>[];

    Future<void> open(
      WidgetTester tester, {
      required bool initialShowName,
    }) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      addTearDown(tester.view.reset);
      sent.clear();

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
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed:
                          () => Navigator.of(context).push(
                            MaterialPageRoute<bool>(
                              builder:
                                  (_) => EditProfileScreen(
                                    initialName: 'Moussa Ali',
                                    initialShowName: initialShowName,
                                  ),
                            ),
                          ),
                      child: const Text('ouvrir'),
                    ),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await http.runWithClient(
        () async {
          await tester.tap(find.text('Enregistrer'));
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _ok();
        }),
      );
    }

    bool switchValue(WidgetTester tester) =>
        tester
            .widget<SwitchListTile>(find.byKey(const Key('showNameSwitch')))
            .value;

    testWidgets('le réglage reflète celui du serveur et s\'explique', (
      tester,
    ) async {
      await open(tester, initialShowName: false);

      expect(switchValue(tester), isFalse);
      expect(find.text('Afficher mon nom aux autres abonnés'), findsOneWidget);
      expect(find.textContaining('Moussa A.'), findsOneWidget);
    });

    testWidgets('enregistrer sans y toucher n\'envoie pas show_name', (
      tester,
    ) async {
      await open(tester, initialShowName: false);

      await save(tester);

      expect(sent, hasLength(1));
      expect(sent.single.containsKey('show_name'), isFalse);
    });

    testWidgets('le couper puis enregistrer envoie show_name: false', (
      tester,
    ) async {
      await open(tester, initialShowName: true);

      await tester.tap(find.byKey(const Key('showNameSwitch')));
      await tester.pump();
      expect(switchValue(tester), isFalse);
      await save(tester);

      expect(sent.single['show_name'], isFalse);
    });

    testWidgets('le rallumer puis enregistrer envoie show_name: true', (
      tester,
    ) async {
      await open(tester, initialShowName: false);

      await tester.tap(find.byKey(const Key('showNameSwitch')));
      await tester.pump();
      await save(tester);

      expect(sent.single['show_name'], isTrue);
    });

    testWidgets('le couper puis le rallumer revient à ne rien envoyer', (
      tester,
    ) async {
      await open(tester, initialShowName: true);

      await tester.tap(find.byKey(const Key('showNameSwitch')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('showNameSwitch')));
      await tester.pump();
      await save(tester);

      expect(sent.single.containsKey('show_name'), isFalse);
    });
  });
}
