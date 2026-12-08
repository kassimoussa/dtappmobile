import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/providers/auth_provider.dart';
import 'package:dtservices/screens/auth/pin/pin_management_screen.dart';
import 'package:dtservices/screens/auth/pin/pin_reset_otp_screen.dart';
import 'package:dtservices/screens/auth/pin/pin_reset_screen.dart';
import 'package:dtservices/screens/auth/pin/pin_setup_screen.dart';
import 'package:dtservices/services/otp_rate_limiter.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:dtservices/widgets/pin_keyboard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// « PIN oublié » : le serveur exige la preuve (`reset_token`) remise à la
/// vérification d'un OTP demandé pour cela.

const _phone = '25377000000';

final _requests = <http.Request>[];

/// `data` renvoyé par la vérification de l'OTP.
Map<String, dynamic> _verifyData = {'reset_token': 'preuve-1'};

/// Statut de la réponse à `/mobile/reset-pin`.
int _resetStatus = 200;

final _server = MockClient((request) async {
  _requests.add(request);
  final path = request.url.path;
  if (path.endsWith('/reset-pin') && _resetStatus != 200) {
    return http.Response(
      jsonEncode({'message': 'Motif du serveur'}),
      _resetStatus,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
  final data =
      path.endsWith('/otp/verify') ? _verifyData : {'session_token': 'tok-123'};
  return http.Response(
    jsonEncode({'status': 'success', 'data': data}),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

Future<T> _withServer<T>(Future<T> Function() body) =>
    http.runWithClient(body, () => _server);

Map<String, dynamic> _bodyOf(String route) =>
    jsonDecode(_requests.lastWhere((r) => r.url.path.endsWith(route)).body)
        as Map<String, dynamic>;

Future<AuthProvider> _newProvider() async {
  final auth = AuthProvider();
  // Laisse finir le nettoyage de démarrage lancé par le constructeur.
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return auth;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    // Version de l'app jointe à la vérification de l'OTP.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/package_info'),
          (_) async => <String, dynamic>{
            'appName': 'DJIBTEL',
            'packageName': 'com.djiboutitelecom.dtappmobile',
            'version': '1.0.0',
            'buildNumber': '3',
          },
        );
    // L'écran de saisie du code écoute les SMS : rien à écouter ici.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('sms_autofill'),
          (_) async => null,
        );
    SharedPreferences.setMockInitialValues({});
    await UserSession.clearSession();
    _requests.clear();
    _verifyData = {'reset_token': 'preuve-1'};
    _resetStatus = 200;
  });

  test('l’OTP de réinitialisation est demandé comme tel', () async {
    await _withServer(() async {
      final auth = await _newProvider();

      await auth.sendOtp(_phone, forPinReset: true);
      expect(_bodyOf('/otp/send')['purpose'], 'pin_reset');

      await auth.sendOtp('25377111111');
      expect(_bodyOf('/otp/send').containsKey('purpose'), isFalse);
    });
  });

  test('la preuve est renvoyée avec le nouveau PIN, sans session', () async {
    await _withServer(() async {
      final auth = await _newProvider();
      await auth.verifyOtpForReset(_phone, '123456');

      expect(await auth.resetPin(_phone, '1357', '1357'), isTrue);

      expect(_bodyOf('/reset-pin')['reset_token'], 'preuve-1');
      final request = _requests.last;
      expect(request.headers.containsKey('Authorization'), isFalse);
    });
  });

  test('serveur qui ne remet pas de preuve : rien d’ajouté', () async {
    await _withServer(() async {
      _verifyData = {};
      final auth = await _newProvider();
      await auth.verifyOtpForReset(_phone, '123456');

      await auth.resetPin(_phone, '1357', '1357');

      expect(_bodyOf('/reset-pin').containsKey('reset_token'), isFalse);
    });
  });

  test('la preuve d’un numéro ne sert pas pour un autre', () async {
    await _withServer(() async {
      final auth = await _newProvider();
      await auth.verifyOtpForReset(_phone, '123456');

      await auth.resetPin('25377111111', '1357', '1357');

      expect(_bodyOf('/reset-pin').containsKey('reset_token'), isFalse);
    });
  });

  test(
    'connecté : la session, révoquée par le serveur, est terminée',
    () async {
      await _withServer(() async {
        final auth = await _newProvider();
        await auth.loginWithPin(_phone, '1234');
        await auth.verifyOtpForReset(_phone, '123456');

        await auth.resetPin(_phone, '1357', '1357');

        expect(_requests.last.headers.containsKey('Authorization'), isFalse);
        expect(auth.isAuthenticated, isFalse);
        expect(await UserSession.isAuthenticated(), isFalse);
      });
    },
  );

  test('refus du serveur : preuve à redemander ou limite atteinte', () async {
    await _withServer(() async {
      final auth = await _newProvider();
      for (final (status, code) in [
        (401, 'reset_proof_invalid'),
        (403, 'reset_proof_invalid'),
        (429, 'reset_limit'),
      ]) {
        _resetStatus = status;

        expect(await auth.resetPin(_phone, '1357', '1357'), isFalse);
        expect(auth.errorCode, code, reason: '$status');
        expect(auth.errorMessage, 'Motif du serveur');
      }
    });
  });

  testWidgets('réglages, « Code PIN oublié » : le vrai parcours', (
    tester,
  ) async {
    await _withServer(() async {
      final auth = AuthProvider();
      await tester.pump(const Duration(milliseconds: 100));
      await auth.loginWithPin(_phone, '1234');
      final overflow = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflowed')) return;
        overflow?.call(details);
      };
      addTearDown(() => FlutterError.onError = overflow);
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(412, 915) * 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: auth,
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
                return const PinManagementScreen();
              },
            ),
          ),
        ),
      );

      await tester.tap(
        find.text(lookupAppLocalizations(const Locale('fr')).forgotPinOption),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PinResetScreen), findsOneWidget);

      final send = find.text(
        lookupAppLocalizations(const Locale('fr')).sendCode,
      );
      await tester.ensureVisible(send);
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(_bodyOf('/otp/send')['purpose'], 'pin_reset');

      // L'écran de saisie du code s'affiche, et le code saisi est vérifié.
      expect(find.byType(PinResetOtpScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), '123456');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(_bodyOf('/otp/verify')['otp'], '123456');
      expect(find.byType(PinSetupScreen), findsOneWidget);

      // Preuve refusée au moment d'enregistrer le PIN : un nouveau code est
      // demandé.
      _resetStatus = 403;
      Future<void> typePin() async {
        for (final digit in ['1', '3', '5', '7']) {
          final key = find.descendant(
            of: find.byType(PinKeyboard),
            matching: find.text(digit),
          );
          await tester.ensureVisible(key);
          await tester.tap(key);
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
      }

      await typePin();
      await typePin();
      // Les 5 minutes de la preuve dépassent le délai entre deux SMS.
      await OtpRateLimiter.reset(_phone);
      await tester.tap(
        find.text(lookupAppLocalizations(const Locale('fr')).getNewCode),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PinResetOtpScreen), findsOneWidget);
      expect(find.byType(PinSetupScreen), findsNothing);
      final sent = _requests.where((r) => r.url.path.endsWith('/otp/send'));
      expect(sent, hasLength(2), reason: 'un nouveau code est envoyé');
      expect(_bodyOf('/otp/send')['purpose'], 'pin_reset');
      // Ferme les écrans pour arrêter leurs minuteurs.
      await tester.pumpWidget(const SizedBox());
    });
  });
}
