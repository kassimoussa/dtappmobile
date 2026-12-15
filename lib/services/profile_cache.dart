// lib/services/profile_cache.dart
import 'package:flutter/foundation.dart';

/// Dernier profil chargé (le `data` de `/mobile/profile`), gardé en mémoire.
///
/// Partagé entre l'écran profil et l'accueil. [profile] est un
/// [ValueNotifier] : l'accueil affiche le prénom dès qu'il est connu et suit
/// un changement de nom fait depuis le profil. Il est vidé avec la session
/// (`UserSession.clearSession`), sinon un autre compte verrait le prénom du
/// précédent.
class ProfileCache {
  ProfileCache._();

  static final ValueNotifier<Map<String, dynamic>?> profile = ValueNotifier(
    null,
  );

  static void clear() => profile.value = null;

  /// Réglage « Afficher mon nom aux autres abonnés » d'après [data] (le `data`
  /// de `/mobile/profile` ou de `/mobile/update-profile`). Vrai par défaut,
  /// comme sur le serveur : un profil qui n'en parle pas (ancien serveur,
  /// réponse partielle) ne doit pas faire croire que le nom est masqué.
  static bool showName(Map<String, dynamic>? data) {
    final user = data?['user'];
    final value =
        (user is Map ? user['show_name'] : null) ?? data?['show_name'];
    if (value is bool) return value;
    if (value is num) return value != 0;
    return true;
  }

  /// Prénom d'après [data], ou `null` si le profil n'a pas de nom.
  ///
  /// Le backend ne stocke qu'un champ `name` libre : le prénom est son
  /// premier mot.
  static String? firstName(Map<String, dynamic>? data) {
    final user = data?['user'];
    final name = user is Map ? user['name'] : null;
    if (name is! String) return null;
    final first = name.trim().split(RegExp(r'\s+')).first;
    return first.isEmpty ? null : first;
  }
}
