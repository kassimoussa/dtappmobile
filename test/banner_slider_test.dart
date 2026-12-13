import 'dart:convert';

import 'package:dtservices/services/banner_service.dart';
import 'package:dtservices/utils/responsive_size.dart';
import 'package:dtservices/widgets/banner_slider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// Carrousel des bannières sur un téléphone dont la largeur logique n'est pas
/// entière (1080 px à 2,75 = 392,73) : les erreurs d'arrondi ne doivent pas
/// déclencher l'assertion de mise en page du `PageView`.

final _server = MockClient(
  (_) async => http.Response(
    jsonEncode({
      'success': true,
      'data': [
        for (final id in [1, 2])
          {'id': id, 'title': 'B$id', 'image_url': '/b$id.png', 'order': id},
      ],
    }),
    200,
  ),
);

void main() {
  setUp(BannerService.clearCache);

  testWidgets('défile sans erreur de mise en page', (tester) async {
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);

    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              ResponsiveSize.init(context);
              return const Scaffold(
                body: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: BannerSlider(),
                ),
              );
            },
          ),
        ),
      );
      // Chargement, puis deux défilements automatiques (toutes les 5 s).
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }, () => _server);

    expect(find.byType(PageView), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Ferme le carrousel : son minuteur s'arrête.
    await tester.pumpWidget(const SizedBox());
  });
}
