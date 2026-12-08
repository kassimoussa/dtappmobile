import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dtservices/generated/l10n/app_localizations.dart';
import 'package:dtservices/providers/balance_provider.dart';
import 'package:dtservices/screens/transfer_credit/transfer_input_screen.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Les bornes du serveur pour un transfert : 50 à 100 000 DJF, multiple de 5.

class _RichBalanceProvider extends BalanceProvider {
  @override
  double get solde => 1000000;
}

void main() {
  testWidgets('montant : les bornes du serveur', (tester) async {
    SharedPreferences.setMockInitialValues({});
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
      ChangeNotifierProvider<BalanceProvider>(
        create: (_) => _RichBalanceProvider(),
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
              return const TransferInputScreen(phoneNumber: '77000000');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('fr'));
    final errors = [
      l10n.amountMinimum,
      l10n.amountMultipleOfFive,
      l10n.amountMaximum,
    ];

    for (final (amount, expected) in [
      ('45', l10n.amountMinimum),
      ('52', l10n.amountMultipleOfFive),
      ('50', null),
      ('100000', null),
      ('100005', l10n.amountMaximum),
    ]) {
      await tester.enterText(find.byType(TextFormField).last, amount);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      for (final error in errors) {
        expect(
          find.text(error),
          error == expected ? findsOneWidget : findsNothing,
          reason: '$amount : $error',
        );
      }
    }
  });
}
