import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/config/app_config.dart';
// lib/services/profile_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'profile_cache.dart';
import 'user_session.dart';

class ProfileService {
  static String get profileUrl => '${AppConfig.baseUrl}/mobile/profile';
  static String get updateProfileUrl =>
      '${AppConfig.baseUrl}/mobile/update-profile';

  /// Cache en mémoire du dernier profil chargé, pour éviter d'afficher
  /// l'écran de chargement à chaque ouverture de l'écran profil. Il vit dans
  /// [ProfileCache], que l'accueil écoute pour afficher le prénom.
  static Map<String, dynamic>? get cachedProfile => ProfileCache.profile.value;
  static set cachedProfile(Map<String, dynamic>? value) =>
      ProfileCache.profile.value = value;

  /// Récupère le profil utilisateur complet
  static Future<Map<String, dynamic>?> getUserProfile() async {
    try {
      // Vérifier l'authentification
      final sessionToken = await UserSession.getSessionToken();
      if (sessionToken == null) {
        debugPrint('Profile Service: Aucun session token');
        return null;
      }

      debugPrint('Profile Service: récupération du profil');

      // Appeler l'API
      final response = await http.post(
        Uri.parse(profileUrl),
        headers: await ApiClient.authHeaders(),
        body: jsonEncode({'session_token': sessionToken}),
      );

      debugPrint('Profile API: ${response.statusCode} - ${response.body}');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);

        if (responseData['status'] == 'success') {
          cachedProfile = responseData['data'];
          return cachedProfile;
        } else {
          debugPrint('Profile API: Échec - ${responseData['message']}');
          return null;
        }
      } else {
        debugPrint('Profile API: Erreur HTTP ${response.statusCode}');
        return null;
      }
    } catch (e) {
      debugPrint('Erreur Profile Service: $e');
      return null;
    }
  }

  /// Met à jour le profil utilisateur
  static Future<bool> updateUserProfile({
    required String name,
    required String email,
    bool? showName,
  }) async {
    try {
      // Vérifier l'authentification
      final sessionToken = await UserSession.getSessionToken();
      if (sessionToken == null) {
        debugPrint('Update Profile: Aucun session token');
        return false;
      }

      debugPrint('Update Profile: mise à jour du profil');

      // Préparer les données
      final payload = <String, dynamic>{'session_token': sessionToken};

      // Ajouter seulement les champs non vides
      if (name.isNotEmpty) {
        payload['name'] = name;
      }
      if (email.isNotEmpty) {
        payload['email'] = email;
      }
      // Absent, le champ laisse le réglage tel qu'il est sur le serveur : on
      // ne l'envoie que lorsque l'utilisateur l'a changé.
      if (showName != null) {
        payload['show_name'] = showName;
      }

      debugPrint('Update Profile payload: ${jsonEncode(payload)}');

      // Appeler l'API
      final response = await http.post(
        Uri.parse(updateProfileUrl),
        headers: await ApiClient.authHeaders(),
        body: jsonEncode(payload),
      );

      debugPrint(
        'Update Profile API: ${response.statusCode} - ${response.body}',
      );

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        if (responseData['status'] == 'success') {
          debugPrint('Profil mis à jour avec succès');
          return true;
        }
        final msg = responseData['message'] as String? ?? '';
        throw Exception(msg.isNotEmpty ? msg : 'Échec de la mise à jour');
      } else if (response.statusCode == 422) {
        // Erreur de validation — extraire le premier message du champ errors
        final responseData = jsonDecode(response.body) as Map<String, dynamic>;
        final errors = responseData['errors'] as Map<String, dynamic>?;
        String msg = responseData['message'] as String? ?? '';
        if (errors != null && errors.isNotEmpty) {
          final firstField = errors.values.first;
          if (firstField is List && firstField.isNotEmpty) {
            msg = firstField.first as String;
          }
        }
        throw Exception(msg.isNotEmpty ? msg : 'Données invalides');
      } else {
        debugPrint('Update Profile: Erreur HTTP ${response.statusCode}');
        throw Exception('Erreur serveur (${response.statusCode})');
      }
    } catch (e) {
      debugPrint('Erreur Update Profile: $e');
      return false;
    }
  }
}
