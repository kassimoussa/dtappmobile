import 'package:dtservices/utils/responsive_size.dart';
import 'package:dtservices/widgets/screen_snack_bars.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Écran factice qui affiche des bandeaux comme un écran de paiement.
class _PaymentLikeScreen extends StatefulWidget {
  const _PaymentLikeScreen();

  @override
  State<_PaymentLikeScreen> createState() => _PaymentLikeScreenState();
}

class _PaymentLikeScreenState extends State<_PaymentLikeScreen>
    with ScreenSnackBars {
  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed:
                () => showScreenSnackBar(
                  errorSnackBar('Le numero beneficiaire est suspendu'),
                ),
            child: const Text('erreur 1'),
          ),
          TextButton(
            onPressed: () => showScreenSnackBar(errorSnackBar('Autre erreur')),
            child: const Text('erreur 2'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('quitter'),
          ),
        ],
      ),
    );
  }
}

/// Accueil (ou page de connexion) d'où l'on ouvre l'écran de paiement.
Future<void> _openPaymentScreen(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder:
            (context) => Scaffold(
              body: TextButton(
                onPressed:
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const _PaymentLikeScreen(),
                      ),
                    ),
                child: const Text('ouvrir'),
              ),
            ),
      ),
    ),
  );
  await tester.tap(find.text('ouvrir'));
  await tester.pumpAndSettle();
}

void main() {
  group('errorSnackBar', () {
    testWidgets('sans bouton d\'action, et donc pas persistant', (
      tester,
    ) async {
      late SnackBar bar;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              ResponsiveSize.init(context);
              bar = errorSnackBar('x');
              return const SizedBox();
            },
          ),
        ),
      );

      expect(bar.action, isNull);
      expect(bar.persist, isFalse);
      expect(bar.duration, errorSnackBarDuration);
    });

    test('la cause du bug : avec une action, un SnackBar ne se ferme jamais', () {
      final withAction = SnackBar(
        content: const Text('x'),
        action: SnackBarAction(label: 'Réessayer', onPressed: () {}),
      );

      expect(withAction.persist, isTrue);
    });
  });

  group('ScreenSnackBars', () {
    testWidgets('le bandeau disparaît quand on quitte l\'écran', (tester) async {
      await _openPaymentScreen(tester);

      await tester.tap(find.text('erreur 1'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Le numero beneficiaire est suspendu'), findsOneWidget);

      await tester.tap(find.text('quitter'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sans quitter l\'écran, il se ferme seul', (tester) async {
      await _openPaymentScreen(tester);

      await tester.tap(find.text('erreur 1'));
      // Fin de l'animation d'entrée : c'est là que material_ui arme le minuteur.
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pump(errorSnackBarDuration);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('un nouveau bandeau remplace l\'ancien, et part aussi avec l\'écran',
        (tester) async {
      await _openPaymentScreen(tester);

      await tester.tap(find.text('erreur 1'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('erreur 2'));
      await tester.pumpAndSettle();
      expect(find.text('Autre erreur'), findsOneWidget);
      expect(find.text('Le numero beneficiaire est suspendu'), findsNothing);

      await tester.tap(find.text('quitter'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
