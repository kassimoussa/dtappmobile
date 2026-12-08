import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_config.dart';

/// Client HTTP tolérant à une panne d'un des deux points d'entrée du backend.
///
/// Le domaine et l'IP servent le même backend et présentent chacun un
/// certificat valide. Ce client :
///  1. aligne toute requête backend sur l'origine active
///     ([AppConfig.normalize]) — schéma et hôte, quelle que soit l'URL écrite
///     dans le code ou renvoyée par l'API ;
///  2. en cas d'échec purement réseau (DNS, connexion refusée, TLS, timeout),
///     rejoue une **lecture** (`GET`, `HEAD`) sur l'hôte de secours, **sans
///     changer de schéma** : la bascule contourne une panne d'hôte, jamais le
///     chiffrement ;
///  3. mémorise l'hôte qui a fonctionné pour les requêtes suivantes et les
///     prochains lancements.
///
/// ⚠️ **Un envoi (`POST`, `PUT`…) n'est jamais rejoué.** Après une coupure ou un
/// délai dépassé, on ignore si le serveur l'a reçu, et les deux hôtes mènent au
/// même backend : rejouer un paiement pouvait débiter deux fois. L'échec remonte
/// à l'appelant et la sonde cherche l'hôte qui répond, pour la tentative
/// suivante.
///
/// Les requêtes vers des services tiers (Cloudflare, Firebase, Google Maps…)
/// passent sans modification.
///
/// Branché globalement dans `main.dart` via `runWithClient`, il couvre aussi
/// bien `ApiClient` que les appels `http.get/post` directs des services.
class BackendFailoverClient extends http.BaseClient {
  BackendFailoverClient({http.Client? inner})
      // Zone.root : évite de récupérer ce même client via la fabrique
      // installée par `runWithClient` (récursion infinie).
      : _inner = inner ?? Zone.root.run(() => http.Client());

  /// Délai laissé au premier hôte avant de tenter le second.
  /// Volontairement court : un hôte injoignable ne renvoie rien, inutile
  /// d'attendre le timeout applicatif complet.
  static const Duration _firstAttemptTimeout = Duration(seconds: 10);

  /// Attente maximale d'un envoi. Plus longue, car il n'y a pas de second
  /// essai : couper tôt annoncerait « issue inconnue » pour un serveur lent.
  static const Duration _writeTimeout = Duration(seconds: 30);

  /// Méthodes qui ne changent rien sur le serveur : les seules rejouables.
  static const Set<String> _replayableMethods = {'GET', 'HEAD'};

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // Sonde de joignabilité : passe telle quelle, sans réécriture ni bascule.
    if (request.headers.containsKey(AppConfig.probeHeader)) {
      request.headers.remove(AppConfig.probeHeader);
      return _inner.send(request);
    }

    if (!AppConfig.isBackend(request.url)) {
      return _inner.send(request);
    }

    // Le corps est mis en tampon : une requête finalisée n'est pas rejouable.
    final body = await request.finalize().toBytes();
    final headers = Map<String, String>.from(request.headers);
    final primary = AppConfig.normalize(request.url);

    if (!_replayableMethods.contains(request.method.toUpperCase())) {
      return _sendOnce(_rebuild(request, headers, body, primary));
    }

    try {
      return await _inner
          .send(_rebuild(request, headers, body, primary))
          .timeout(_firstAttemptTimeout);
    } catch (error) {
      if (!_isNetworkFailure(error)) rethrow;

      final fallback = AppConfig.withFallbackHost(primary);
      if (fallback == null) rethrow;

      debugPrint(
        '🌐 Failover: ${primary.host} a échoué (${error.runtimeType}) '
        '→ nouvelle tentative sur ${fallback.host}${primary.path}',
      );

      final response =
          await _inner.send(_rebuild(request, headers, body, fallback));
      // Le secours fonctionne : il devient l'hôte actif.
      unawaited(AppConfig.setActiveHost(fallback.host));
      return response;
    }
  }

  /// Envoie une écriture (paiement, PIN, OTP…) une seule fois.
  Future<http.StreamedResponse> _sendOnce(http.Request request) async {
    try {
      return await _inner.send(request).timeout(_writeTimeout);
    } catch (error) {
      if (_isNetworkFailure(error)) {
        debugPrint(
          '🌐 Envoi échoué sur ${request.url.host} (${error.runtimeType}), '
          'non rejoué : ${request.url.path}',
        );
        unawaited(AppConfig.probe());
      }
      rethrow;
    }
  }

  /// Reconstruit une requête rejouable vers [url].
  http.Request _rebuild(
    http.BaseRequest source,
    Map<String, String> headers,
    Uint8List body,
    Uri url,
  ) {
    return http.Request(source.method, url)
      ..headers.addAll(headers)
      ..followRedirects = source.followRedirects
      ..maxRedirects = source.maxRedirects
      ..persistentConnection = source.persistentConnection
      ..bodyBytes = body;
  }

  /// Distingue un échec de transport (à rejouer sur l'autre hôte) d'une
  /// réponse applicative en erreur (à laisser remonter telle quelle).
  bool _isNetworkFailure(Object error) =>
      error is SocketException ||
      error is HandshakeException ||
      error is TlsException ||
      error is HttpException ||
      error is http.ClientException ||
      error is TimeoutException;

  @override
  void close() => _inner.close();
}
