import 'dart:convert';

import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/services/recent_recipients_service.dart';
import 'package:dtservices/services/recipient_name_cache.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter/foundation.dart';

/// Nom d'un destinataire, demandé au backend (`POST /api/mobile/recipient-name`).
///
/// Le serveur répond toujours `200` avec `data.name` : le nom **abrégé**
/// (« Moussa A. ») de l'abonné, ou `null`. Le `null` couvre sans distinction
/// un numéro inconnu, un abonné sans nom, un compte désactivé ou en cours de
/// suppression et un abonné qui a coupé « Afficher mon nom » : l'app ne peut
/// donc pas s'en servir pour savoir si un numéro existe, et n'essaie pas.
///
/// Ce nom ne sert qu'à rassurer l'utilisateur avant de payer : **rien ici ne
/// doit jamais bloquer ni retarder un paiement**. Toute panne (réseau, 5xx,
/// limite atteinte, réponse illisible) donne `null`, sans erreur ni nouvel
/// essai. Limites côté serveur : 20 appels par minute et 200 par jour et par
/// abonné.
class RecipientNameService {
  RecipientNameService._();

  /// Au-delà, on laisse tomber : l'écran de confirmation ne doit pas attendre.
  static const Duration timeout = Duration(seconds: 5);

  /// Une réponse reste valable ce temps, en mémoire seulement : revenir sur
  /// l'écran (après un refus, par exemple) ne refait pas l'appel.
  static const Duration cacheTtl = Duration(minutes: 5);

  /// Attente appliquée après une réponse 429 sans `retry_after` lisible.
  static const Duration defaultCooldown = Duration(minutes: 1);

  /// Horloge remplaçable par les tests.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Nom à montrer pour [rawNumber] : celui du serveur, sinon celui du
  /// répertoire (voir [RecentRecipientsService.nameFor]). `null` si aucun.
  /// Ne lève jamais : un nom manquant ne doit jamais gêner l'écran.
  static Future<String?> displayName(String rawNumber) async {
    try {
      return await lookup(rawNumber) ??
          await RecentRecipientsService.nameFor(rawNumber);
    } catch (e) {
      debugPrint('RecipientNameService: nom indisponible ($e)');
      return null;
    }
  }

  /// Nom abrégé de [rawNumber] d'après le serveur, ou `null`.
  ///
  /// Sans requête (donc sans compter dans la limite) pour un numéro invalide,
  /// pour son propre numéro, sans session, et pendant la pause qui suit un 429.
  static Future<String?> lookup(String rawNumber) async {
    final number = RecipientBook.normalize(rawNumber);
    if (number == null) return null;

    final now = clock();
    final paused = RecipientNameCache.pausedUntil;
    if (paused != null && now.isBefore(paused)) return null;

    final cached = RecipientNameCache.answers[number];
    if (cached != null && now.difference(cached.at) < cacheTtl) {
      return cached.name;
    }

    try {
      // Sans jeton, la route répondrait 401 et `ApiClient` terminerait la
      // session : inutile de poser la question.
      final token = await UserSession.getSessionToken();
      if (token == null || token.isEmpty) return null;

      final own = await UserSession.getPhoneNumber();
      if (own != null && RecipientBook.normalize(own) == number) return null;

      final response = await ApiClient.post('/mobile/recipient-name', {
        'msisdn': number,
      }).timeout(timeout);

      if (response.statusCode == 429) {
        RecipientNameCache.pausedUntil = clock().add(
          _retryAfter(response.body),
        );
        return null;
      }
      if (response.statusCode != 200) return null;

      final name = _parseName(response.body);
      RecipientNameCache.answers[number] = RecipientNameAnswer(name, clock());
      return name;
    } catch (e) {
      // Pas de numéro dans le journal : c'est celui d'un tiers.
      debugPrint('RecipientNameService: nom indisponible ($e)');
      return null;
    }
  }

  static String? _parseName(String body) {
    final json = jsonDecode(body);
    if (json is! Map || json['status'] != 'success') return null;
    final data = json['data'];
    final name = data is Map ? data['name'] : null;
    if (name is! String) return null;
    final trimmed = name.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Duration _retryAfter(String body) {
    try {
      final json = jsonDecode(body);
      final data = json is Map ? json['data'] : null;
      final seconds = data is Map ? data['retry_after'] : null;
      if (seconds is num && seconds > 0) {
        return Duration(seconds: seconds.ceil());
      }
    } catch (_) {
      // Corps illisible : on prend la pause par défaut.
    }
    return defaultCooldown;
  }
}
