// lib/utils/external_link.dart
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Signature de `launchUrl`, remplaçable en test.
typedef LinkLauncher = Future<bool> Function(Uri uri, {LaunchMode mode});

/// Ouvre [uri] hors de l'app (navigateur, composeur, cartes). Renvoie `false`
/// si rien ne peut l'ouvrir ou si le lancement échoue : l'appelant décide du
/// message à afficher, cette fonction ne lève jamais.
///
/// Pas de `canLaunchUrl` avant : sur Android 11+ il répond « non » pour un
/// schéma (`tel:`, `https:`) tant que le manifeste ne déclare pas de
/// `<queries>` correspondante, alors que `launchUrl` ouvre bien l'application.
/// Les liens venus du serveur passent d'abord par `parseWebLink`.
Future<bool> openExternalLink(
  Uri uri, {
  LinkLauncher launcher = launchUrl,
}) async {
  try {
    return await launcher(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    // Le type seulement : le message d'une PlatformException reprend l'adresse.
    debugPrint('Lien externe : ouverture impossible (${e.runtimeType})');
    return false;
  }
}
