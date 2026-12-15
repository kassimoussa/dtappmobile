// lib/services/recipient_name_cache.dart

/// Mémoire de [RecipientNameService] : réponses récentes et pause après un 429.
///
/// Vit en mémoire seulement (jamais sur disque : ce sont des noms de tiers) et
/// dans son propre fichier pour que `UserSession.clearSession` puisse la vider
/// sans dépendre du client HTTP, comme [ProfileCache]. Sans ce vidage, un autre
/// compte verrait les réponses du précédent et hériterait de sa pause.
class RecipientNameCache {
  RecipientNameCache._();

  static final Map<String, RecipientNameAnswer> answers = {};

  /// Pas d'appel avant cet instant (réponse 429 du serveur).
  static DateTime? pausedUntil;

  static void clear() {
    answers.clear();
    pausedUntil = null;
  }
}

/// Réponse du serveur pour un numéro ; [name] est null quand il n'y a rien à
/// montrer.
class RecipientNameAnswer {
  final String? name;
  final DateTime at;
  const RecipientNameAnswer(this.name, this.at);
}
