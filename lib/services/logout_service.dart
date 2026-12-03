import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/config/app_config.dart';
// lib/services/logout_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'forfait_reminder_service.dart';
import 'notification_store.dart';
import 'user_session.dart';
import '../widgets/promo_popup_dialog.dart';

class LogoutService {
  static String get logoutUrl => '${AppConfig.baseUrl}/mobile/logout';

  /// Révoque côté serveur un jeton déjà retiré de l'appareil. Ne lève jamais :
  /// sans réseau, la session locale est de toute façon terminée.
  ///
  /// Reçoit le jeton en paramètre plutôt que de le lire dans [UserSession] :
  /// l'appelant a déjà nettoyé la session locale, et une réponse tardive ne
  /// doit pas pouvoir effacer une session créée entre-temps.
  static Future<void> revokeToken(String sessionToken) async {
    try {
      final response = await http
          .post(
            Uri.parse(logoutUrl),
            headers: {
              ...ApiClient.publicHeaders,
              'Authorization': 'Bearer $sessionToken',
            },
            body: jsonEncode({'session_token': sessionToken}),
          )
          .timeout(const Duration(seconds: 10));
      debugPrint('Logout (révocation) API: ${response.statusCode}');
    } catch (e) {
      debugPrint('⚠️ Révocation du jeton impossible: $e');
    }
  }

  /// Effectue la déconnexion complète (API + local)
  /// NOTE: Le token FCM n'est PAS supprimé pour permettre les notifications
  /// même après déconnexion
  static Future<bool> logout() async {
    // Déconnexion voulue : les rappels d'expiration de ce compte s'arrêtent.
    // La fin d'une session (app fermée, inactivité) ne passe pas par ici et les
    // garde, c'est leur raison d'être.
    await ForfaitReminderService.cancelAll();

    try {
      // Récupérer le session token
      final sessionToken = await UserSession.getSessionToken();

      if (sessionToken == null) {
        debugPrint('Logout: Aucun session token trouvé');
        // Nettoyer quand même localement
        await UserSession.clearSession();
        return true;
      }

      debugPrint(
        'Logout: Appel API avec token: ${sessionToken.substring(0, 10)}...',
      );

      // Le token FCM est conservé volontairement pour continuer à recevoir
      // les notifications même après déconnexion (transferts, cadeaux, etc.)
      // clear-token n'est appelé que si l'user désactive explicitement les notifs.

      // Appeler l'API logout
      final response = await http.post(
        Uri.parse(logoutUrl),
        headers: await ApiClient.authHeaders(),
        body: jsonEncode({'session_token': sessionToken}),
      );

      debugPrint('Logout API: ${response.statusCode} - ${response.body}');

      // 3. Nettoyer la session locale dans tous les cas
      await UserSession.clearSession();
      await NotificationStore().switchUser('');
      PromoPopupDialog.resetSession();

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        debugPrint('✅ Logout réussi: ${responseData['message']}');
        return true;
      } else {
        debugPrint('⚠️ Logout API failed: ${response.statusCode}');
        // Même en cas d'erreur API, on considère le logout local comme réussi
        return true;
      }
    } catch (e) {
      debugPrint('❌ Erreur lors du logout: $e');

      // En cas d'erreur, nettoyer quand même localement
      try {
        await UserSession.clearSession();
      } catch (clearError) {
        debugPrint('❌ Erreur nettoyage session: $clearError');
      }

      // Retourner true pour permettre la navigation même en cas d'erreur
      return true;
    }
  }
}
