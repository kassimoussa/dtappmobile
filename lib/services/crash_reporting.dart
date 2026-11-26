// lib/services/crash_reporting.dart
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Destination des rapports : Crashlytics en production, un double en test.
abstract class CrashSink {
  Future<void> setCollectionEnabled(bool enabled);

  Future<void> record(
    Object error,
    StackTrace? stack, {
    required bool fatal,
    String? reason,
  });
}

class _FirebaseCrashSink implements CrashSink {
  @override
  Future<void> setCollectionEnabled(bool enabled) =>
      FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(enabled);

  @override
  Future<void> record(
    Object error,
    StackTrace? stack, {
    required bool fatal,
    String? reason,
  }) => FirebaseCrashlytics.instance.recordError(
    error,
    stack,
    reason: reason,
    fatal: fatal,
  );
}

/// Erreur nettoyée, seule forme sous laquelle un message quitte l'appareil.
class SanitizedError implements Exception {
  const SanitizedError(this.type, this.message);

  /// Type d'origine (`ClientException`, `FormatException`…) : sert à trier.
  final String type;
  final String message;

  @override
  String toString() => message.isEmpty ? type : '$type: $message';
}

/// Rapports de plantage (Firebase Crashlytics).
///
/// **Aucune donnée de l'utilisateur ne doit partir.** Pas d'identifiant
/// utilisateur, et les messages d'erreur sont nettoyés : une exception réseau
/// reprend l'adresse appelée (`…/air/balance/25377XXXXXX`), un `FormatException`
/// cite un morceau de la réponse. Les piles d'appels ne portent que des noms de
/// fichiers et de fonctions.
///
/// Collecte coupée en debug : les erreurs restent dans la console du
/// développeur et ne polluent pas la console Firebase.
class CrashReporting {
  CrashReporting._();

  static CrashSink _sink = _FirebaseCrashSink();

  /// Remplace la destination — tests uniquement.
  @visibleForTesting
  static set sinkForTest(CrashSink value) => _sink = value;

  /// Longueur maximale d'un message envoyé : borne ce qu'une réponse de
  /// serveur citée dans une exception pourrait emporter.
  static const int maxMessageLength = 300;

  /// À appeler une fois, juste après `Firebase.initializeApp`. N'installe les
  /// gestionnaires d'erreurs que si la collecte est active ; sinon les
  /// gestionnaires par défaut (console) restent en place. Ne lève jamais :
  /// sans Crashlytics l'app tourne comme avant.
  static Future<void> init({bool? enabled}) async {
    final collect = enabled ?? !kDebugMode;
    try {
      await _sink.setCollectionEnabled(collect);
    } catch (e) {
      debugPrint('Crashlytics indisponible (${e.runtimeType})');
      return;
    }
    if (!collect) return;

    final previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      previous?.call(details);
      recordFlutterError(details);
    };
    // Erreurs asynchrones non rattrapées (hors framework). `true` : traitées.
    PlatformDispatcher.instance.onError = (error, stack) {
      recordError(error, stack, fatal: true, reason: 'uncaught');
      return true;
    };
  }

  /// Erreur du framework Flutter (construction d'un widget, rendu…).
  static void recordFlutterError(FlutterErrorDetails details) {
    recordError(
      details.exception,
      details.stack,
      fatal: true,
      reason: details.library == null ? 'flutter' : 'flutter/${details.library}',
    );
  }

  /// Envoie [error] nettoyée. Fire-and-forget : un échec d'envoi ne doit
  /// jamais faire planter l'app davantage.
  static void recordError(
    Object error,
    StackTrace? stack, {
    required bool fatal,
    String? reason,
  }) {
    final safe = SanitizedError(error.runtimeType.toString(), scrub('$error'));
    try {
      _sink.record(safe, stack, fatal: fatal, reason: reason).catchError((
        Object e,
      ) {
        debugPrint('Crashlytics : envoi impossible (${e.runtimeType})');
      });
    } catch (e) {
      debugPrint('Crashlytics : envoi impossible (${e.runtimeType})');
    }
  }

  // Valeurs de champs sensibles citées dans un JSON ou un « clé=valeur ».
  static final RegExp _sensitiveField = RegExp(
    r'''("?(?:pin|pincode|new_pin|old_pin|new_pin_confirmation|pin_confirmation|otp|session_token|fcm_token|voucher_code|password)"?\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s,}\]]+)''',
    caseSensitive: false,
  );
  static final RegExp _bearer = RegExp(
    r'Bearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _email = RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+');
  // Numéros (8 chiffres, 253 + 8), codes OTP à 6 chiffres, codes de recharge.
  static final RegExp _longNumber = RegExp(r'\d{6,}');
  // Jetons et identifiants longs.
  static final RegExp _longToken = RegExp(r'[A-Za-z0-9_-]{24,}');

  /// Masque ce qui ressemble à une donnée personnelle ou à un secret, puis
  /// tronque. Prudent plutôt que précis : un message un peu moins lisible vaut
  /// mieux qu'un numéro de téléphone dans la console d'un tiers.
  @visibleForTesting
  static String scrub(String message) {
    var out = message
        .replaceAllMapped(_sensitiveField, (m) => '${m[1]}***')
        .replaceAll(_bearer, 'Bearer ***')
        .replaceAll(_email, '***')
        .replaceAll(_longNumber, '***')
        .replaceAll(_longToken, '***');
    if (out.length > maxMessageLength) {
      out = '${out.substring(0, maxMessageLength)}…';
    }
    return out;
  }
}
