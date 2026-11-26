import 'package:dtservices/utils/external_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart';

/// Ouverture des liens hors de l'app : jamais d'exception, et le résultat dit
/// si l'ouverture a eu lieu.
void main() {
  final tel = Uri(scheme: 'tel', path: '77000000');

  test('ouvre le lien dans l\'application externe et renvoie true', () async {
    Uri? opened;

    final ok = await openExternalLink(
      tel,
      launcher: (uri, {mode = LaunchMode.platformDefault}) async {
        opened = uri;
        return true;
      },
    );

    expect(ok, isTrue);
    expect(opened, tel);
  });

  test('demande le mode « application externe »', () async {
    LaunchMode? received;

    await openExternalLink(
      tel,
      launcher: (uri, {mode = LaunchMode.platformDefault}) async {
        received = mode;
        return true;
      },
    );

    expect(received, LaunchMode.externalApplication);
  });

  test('aucune application ne sait l\'ouvrir : false', () async {
    final ok = await openExternalLink(
      tel,
      launcher: (uri, {mode = LaunchMode.platformDefault}) async => false,
    );

    expect(ok, isFalse);
  });

  test('erreur de la plateforme : false, sans exception', () async {
    final ok = await openExternalLink(
      tel,
      launcher: (uri, {mode = LaunchMode.platformDefault}) async =>
          throw PlatformException(
            code: 'ACTIVITY_NOT_FOUND',
            message: 'No Activity found to handle tel:77000000',
          ),
    );

    expect(ok, isFalse);
  });

  test('erreur inattendue : false, sans exception', () async {
    final ok = await openExternalLink(
      tel,
      launcher: (uri, {mode = LaunchMode.platformDefault}) async =>
          throw StateError('boom'),
    );

    expect(ok, isFalse);
  });
}
