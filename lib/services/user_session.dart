// lib/services/user_session.dart
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../enums/payment_auth_method.dart';
import 'persisted_api_cache.dart';
import 'profile_cache.dart';
import 'recipient_name_cache.dart';

/// Service pour gérer la session utilisateur
/// La session expire après 5 minutes d'inactivité. Elle survit à une mise en
/// arrière-plan, pas à une fermeture de l'app : au démarrage à froid,
/// `AuthProvider` termine la session encore présente sur le disque.
class UserSession {
  /// Durée d'inactivité avant expiration de session
  static const Duration _inactivityTimeout = Duration(minutes: 5);
  // Clés pour SharedPreferences
  static const String _phoneNumberKey = 'user_phone_number';
  static const String _lastActivityTimeKey = 'last_activity_time';
  static const String _lastUsedPhoneKey = 'last_used_phone';
  static const String _isAppRunningKey = 'is_app_running';
  static const String _sessionTokenKey = 'session_token';
  static const String _hasPinKey = 'has_pin';

  // Cache pour optimiser les performances
  // Note: _cachedIsAuthenticated sert de cache rapide, la source de vérité est le timestamp persisté
  static String? _cachedPhoneNumber;
  static bool _cachedIsAuthenticated = false;
  static String? _cachedLastUsedPhone;
  static String? _cachedSessionToken;
  static bool? _cachedHasPin;

  /// Heure de la mise en arrière-plan, `null` tant que l'app est à l'écran.
  /// Seul le temps passé là fait expirer la session d'un processus encore
  /// vivant : à l'écran, rien ne rafraîchit l'activité, et un délai compté
  /// depuis la connexion couperait un utilisateur en pleine opération (au retour
  /// de Face ID, par exemple, qui passe lui aussi par `resumed`).
  static DateTime? _backgroundedAt;

  /// Horloge de la mise en arrière-plan, remplaçable par les tests pour simuler
  /// une longue absence.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Après plus de [_inactivityTimeout] en arrière-plan, le cache mémoire ne vaut
  /// plus : [isAuthenticated] relit alors l'heure notée au départ.
  static void _expireIfAwayTooLong() {
    final since = _backgroundedAt;
    if (since != null && clock().difference(since) > _inactivityTimeout) {
      _cachedIsAuthenticated = false;
    }
  }

  /// Enregistre les informations de session après la vérification OTP réussie
  static Future<void> createSession(
    String phoneNumber, {
    String? sessionToken,
    bool hasPin = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    // Enregistrer l'heure actuelle comme dernière activité
    final now = DateTime.now();
    final activityTimestamp = now.millisecondsSinceEpoch;

    // Enregistrer les données de session
    await prefs.setString(_phoneNumberKey, phoneNumber);
    await prefs.setInt(_lastActivityTimeKey, activityTimestamp);
    await prefs.setBool(_isAppRunningKey, true);
    await prefs.setBool(_hasPinKey, hasPin);

    // Enregistrer le session token si fourni
    if (sessionToken != null) {
      await prefs.setString(_sessionTokenKey, sessionToken);
      _cachedSessionToken = sessionToken;
    }

    // Stocker également comme dernier numéro utilisé
    await prefs.setString(_lastUsedPhoneKey, phoneNumber);

    // Mettre à jour le cache mémoire
    _cachedPhoneNumber = phoneNumber;
    _cachedIsAuthenticated = true;
    _cachedLastUsedPhone = phoneNumber;
    _cachedHasPin = hasPin;
    _backgroundedAt = null;

    debugPrint(
      'Session créée - Phone: $phoneNumber, Token: ${sessionToken != null}, Pin configuré: $hasPin',
    );
  }

  /// Vérifie si l'utilisateur a déjà configuré un PIN
  static Future<bool> hasPin() async {
    if (_cachedHasPin != null) return _cachedHasPin!;

    final prefs = await SharedPreferences.getInstance();
    _cachedHasPin = prefs.getBool(_hasPinKey) ?? false;
    return _cachedHasPin!;
  }

  /// Met à jour le flag hasPin (à appeler après configuration du PIN)
  static Future<void> setPinConfigured(bool configured) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hasPinKey, configured);
    _cachedHasPin = configured;
    debugPrint('UserSession: PIN configuré mis à jour: $configured');
  }

  /// Met à jour le timestamp de dernière activité
  /// À appeler périodiquement lorsque l'utilisateur interagit avec l'app
  static Future<void> updateActivity() async {
    final isAuth = await isAuthenticated();
    if (!isAuth) return;

    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final activityTimestamp = now.millisecondsSinceEpoch;

    await prefs.setInt(_lastActivityTimeKey, activityTimestamp);

    //debugPrint('Activité mise à jour: $now');
  }

  /// Doit être appelé quand l'application passe au premier plan
  static Future<void> appResumed() async {
    // D'abord le verdict sur l'absence, ensuite seulement on l'oublie.
    _expireIfAwayTooLong();
    _backgroundedAt = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isAppRunningKey, true);

    // Si l'app était en arrière-plan trop longtemps, la session a pu expirer
    // On vérifie si la session est toujours valide
    final isValid = await isAuthenticated();
    if (isValid) {
      // Si la session est valide, mettre à jour l'activité
      updateActivity();
    }

    debugPrint('Application revenue au premier plan');
  }

  /// Doit être appelé quand l'application passe en arrière-plan
  static Future<void> appPaused() async {
    // Déjà parti sans être revenu au premier plan : le délai court depuis le
    // premier départ.
    if (_backgroundedAt != null) return;
    // Noté avant tout `await` : un retour immédiat doit le trouver.
    final now = clock();
    _backgroundedAt = now;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isAppRunningKey, false);
    // Enregistrer le moment où l'application est passée en arrière-plan
    await prefs.setInt(_lastActivityTimeKey, now.millisecondsSinceEpoch);

    debugPrint('Application passée en arrière-plan à: $now');
  }

  /// Appelé quand l'application est complètement fermée.
  ///
  /// Sur mobile ce rappel n'est pas fiable (un balayage dans les apps récentes
  /// tue le processus sans le prévenir) : la fin de session ne repose donc pas
  /// dessus mais sur le démarrage à froid suivant, voir `AuthProvider`.
  static Future<void> appTerminated() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isAppRunningKey, false);

    debugPrint('Application terminée');
  }

  /// Vérifie si l'utilisateur est authentifié
  /// La session expire après 5 minutes d'inactivité
  /// Persiste entre les fermetures d'app grâce au timestamp dans SharedPreferences
  static Future<bool> isAuthenticated() async {
    _expireIfAwayTooLong();

    // Cache rapide : si déjà validé en mémoire, pas besoin de lire SharedPreferences
    if (_cachedIsAuthenticated) return true;

    // Cold start : vérifier le timestamp persisté
    final prefs = await SharedPreferences.getInstance();
    final lastActivity = prefs.getInt(_lastActivityTimeKey);
    final phoneNumber = prefs.getString(_phoneNumberKey);

    if (lastActivity == null || phoneNumber == null) return false;

    final elapsed = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(lastActivity),
    );

    if (elapsed <= _inactivityTimeout) {
      // Session encore valide — restaurer le cache mémoire
      _cachedIsAuthenticated = true;
      _cachedPhoneNumber = phoneNumber;
      _cachedSessionToken = prefs.getString(_sessionTokenKey);
      _cachedHasPin = prefs.getBool(_hasPinKey) ?? false;
      return true;
    }

    // Session expirée par inactivité
    debugPrint('Session expirée: inactivité de ${elapsed.inMinutes} min');
    return false;
  }

  /// Récupère le numéro de téléphone de l'utilisateur connecté
  /// Retourne null si l'utilisateur n'est pas authentifié
  static Future<String?> getPhoneNumber() async {
    // Si la session a expiré, on renvoie null (car pas authentifié)
    if (!await isAuthenticated()) {
      return null;
    }

    // Utiliser la valeur en cache si disponible
    if (_cachedPhoneNumber != null) {
      return _cachedPhoneNumber;
    }

    final prefs = await SharedPreferences.getInstance();
    final phoneNumber = prefs.getString(_phoneNumberKey);

    // Mettre à jour le cache
    _cachedPhoneNumber = phoneNumber;

    return phoneNumber;
  }

  /// Récupère le session token de l'utilisateur connecté
  /// Retourne null si l'utilisateur n'est pas authentifié ou si aucun token n'existe
  static Future<String?> getSessionToken() async {
    // Si la session a expiré, on renvoie null
    if (!await isAuthenticated()) {
      return null;
    }

    // Utiliser la valeur en cache si disponible
    if (_cachedSessionToken != null) {
      return _cachedSessionToken;
    }

    final prefs = await SharedPreferences.getInstance();
    final sessionToken = prefs.getString(_sessionTokenKey);

    // Mettre à jour le cache
    _cachedSessionToken = sessionToken;

    return sessionToken;
  }

  /// Récupère le dernier numéro de téléphone utilisé, même si la session a expiré
  /// Utile pour pré-remplir le champ de téléphone lors de la reconnexion
  static Future<String?> getLastUsedPhoneNumber() async {
    // Utiliser la valeur en cache si disponible
    if (_cachedLastUsedPhone != null) {
      return _cachedLastUsedPhone;
    }

    final prefs = await SharedPreferences.getInstance();
    final phoneNumber = prefs.getString(_lastUsedPhoneKey);

    // Mettre à jour le cache
    _cachedLastUsedPhone = phoneNumber;

    return phoneNumber;
  }

  /// Récupère le temps d'inactivité en secondes
  static Future<int> getInactivityTime() async {
    final prefs = await SharedPreferences.getInstance();
    final lastActivityTimestamp = prefs.getInt(_lastActivityTimeKey);

    if (lastActivityTimestamp == null) {
      return 0;
    }

    final lastActivity = DateTime.fromMillisecondsSinceEpoch(
      lastActivityTimestamp,
    );
    final now = DateTime.now();

    return now.difference(lastActivity).inSeconds;
  }

  /// Termine complètement la session utilisateur mais conserve le dernier numéro
  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();

    // Sauvegarder le numéro actuel dans last_used_phone avant de le supprimer
    final currentPhone = prefs.getString(_phoneNumberKey);
    if (currentPhone != null && currentPhone.isNotEmpty) {
      await prefs.setString(_lastUsedPhoneKey, currentPhone);
    }

    await prefs.remove(_lastActivityTimeKey);
    await prefs.remove(_sessionTokenKey);
    await prefs.remove(_hasPinKey); // IMPORTANT: Supprimer le flag PIN
    await prefs.remove(_isAppRunningKey);
    await prefs.remove(_phoneNumberKey); // Supprimer le numéro actuel
    // Conserver _lastUsedPhoneKey pour pré-remplir le champ de connexion
    // Conserver les préférences utilisateur (biométrie par numéro, _isPinEnabledKey, _isOtpEnabledKey)

    // Soldes, packages et forfaits gardés sur disque : liés à la ligne de la
    // session qui se termine.
    await PersistedApiCache.clear(prefs);

    // Réinitialiser le cache
    _cachedPhoneNumber = null;
    _cachedIsAuthenticated = false;
    _cachedSessionToken = null;
    _cachedHasPin = null;
    _backgroundedAt = null;
    ProfileCache.clear();
    RecipientNameCache.clear();

    debugPrint(
      'Session utilisateur terminée - Numéro conservé pour réutilisation',
    );
  }

  /// Supprime toutes les données, y compris le dernier numéro utilisé
  /// À utiliser lors d'une déconnexion explicite par l'utilisateur
  static Future<void> clearAllData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_phoneNumberKey);
    await prefs.remove(_lastActivityTimeKey);
    await prefs.remove(_lastUsedPhoneKey);
    await prefs.remove(_isAppRunningKey);
    await prefs.remove(_sessionTokenKey);
    await prefs.remove(_hasPinKey);
    // Optionnel: supprimer aussi les préférences
    // await prefs.remove('$_isBiometricEnabledPrefix<phoneNumber>');
    // await prefs.remove(_isPinEnabledKey);
    // await prefs.remove(_isOtpEnabledKey);
    await PersistedApiCache.clear(prefs);

    // Réinitialiser tout le cache
    _cachedPhoneNumber = null;
    _cachedIsAuthenticated = false;
    _cachedLastUsedPhone = null;
    _cachedSessionToken = null;
    _cachedHasPin = null;
    _backgroundedAt = null;
    ProfileCache.clear();
    RecipientNameCache.clear();

    debugPrint('Toutes les données utilisateur supprimées');
  }

  // ==================== Préférences de connexion ====================

  static const String _isBiometricEnabledPrefix = 'is_biometric_enabled_';
  static const String _isOtpEnabledKey = 'is_otp_enabled';

  /// Vérifie si l'authentification biométrique est activée pour CE numéro.
  /// Scopé par numéro : la biométrie activée par un compte ne doit jamais
  /// s'appliquer à un autre compte utilisé sur le même appareil.
  static Future<bool> isBiometricEnabled(String phoneNumber) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('$_isBiometricEnabledPrefix$phoneNumber') ?? false;
  }

  /// Active ou désactive l'authentification biométrique pour CE numéro
  static Future<void> setBiometricEnabled(
    String phoneNumber,
    bool enabled,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_isBiometricEnabledPrefix$phoneNumber', enabled);
    debugPrint(
      'Biométrie ${enabled ? "activée" : "désactivée"} pour $phoneNumber',
    );
  }

  static const String _paymentAuthMethodPrefix = 'payment_auth_method_';

  /// Méthode d'authentification exigée pour valider les paiements de CE numéro.
  /// Scopée par numéro comme la biométrie. Par défaut : biométrie, ce qui
  /// reproduit le comportement d'avant l'introduction du réglage.
  static Future<PaymentAuthMethod> getPaymentAuthMethod(
    String phoneNumber,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    return PaymentAuthMethod.fromStorage(
      prefs.getString('$_paymentAuthMethodPrefix$phoneNumber'),
    );
  }

  /// Enregistre la méthode d'authentification des paiements pour CE numéro
  static Future<void> setPaymentAuthMethod(
    String phoneNumber,
    PaymentAuthMethod method,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_paymentAuthMethodPrefix$phoneNumber',
      method.storageValue,
    );
    debugPrint('Paiement : ${method.storageValue} pour $phoneNumber');
  }

  /// Vérifie si l'OTP est activé (par défaut true)
  static Future<bool> isOtpEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_isOtpEnabledKey) ?? true;
  }

  /// Active ou désactive l'OTP
  static Future<void> setOtpEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isOtpEnabledKey, enabled);
    debugPrint('OTP ${enabled ? "activé" : "désactivé"}');
  }

  static const String _isPinEnabledKey = 'is_pin_enabled';

  /// Vérifie si la connexion par PIN est activée (par défaut true)
  static Future<bool> isPinEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_isPinEnabledKey) ?? true;
  }

  /// Active ou désactive la connexion par PIN
  static Future<void> setPinEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isPinEnabledKey, enabled);
    debugPrint('Connexion PIN ${enabled ? "activée" : "désactivée"}');
  }

  // ==================== Stockage sécurisé du PIN pour biométrie ====================

  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    // iOS : « cet appareil seulement ». Par défaut le PIN rejoindrait les
    // sauvegardes chiffrées et suivrait l'utilisateur sur un autre iPhone ;
    // ici il reste sur celui où il a été saisi. La lecture d'un PIN déjà
    // enregistré sous l'ancien réglage continue de fonctionner, et le plugin
    // le réécrit sous le nouveau à la prochaine sauvegarde.
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );

  static const String _securePinPrefix = 'secure_pin_';

  /// Sauvegarde le PIN de manière sécurisée (pour authentification biométrique)
  static Future<void> saveSecurePin(String phoneNumber, String pin) async {
    try {
      final key = '$_securePinPrefix$phoneNumber';
      await _secureStorage.write(key: key, value: pin);
      debugPrint('PIN sauvegardé de manière sécurisée pour $phoneNumber');
    } catch (e) {
      debugPrint('Erreur sauvegarde PIN sécurisé: $e');
    }
  }

  /// Récupère le PIN stocké de manière sécurisée
  static Future<String?> getSecurePin(String phoneNumber) async {
    try {
      final key = '$_securePinPrefix$phoneNumber';
      final pin = await _secureStorage.read(key: key);
      return pin;
    } catch (e) {
      debugPrint('Erreur récupération PIN sécurisé: $e');
      return null;
    }
  }

  /// Supprime le PIN stocké de manière sécurisée
  static Future<void> deleteSecurePin(String phoneNumber) async {
    try {
      final key = '$_securePinPrefix$phoneNumber';
      await _secureStorage.delete(key: key);
      debugPrint('PIN sécurisé supprimé pour $phoneNumber');
    } catch (e) {
      debugPrint('Erreur suppression PIN sécurisé: $e');
    }
  }

  /// Vérifie si un PIN est stocké pour ce numéro
  static Future<bool> hasSecurePin(String phoneNumber) async {
    final pin = await getSecurePin(phoneNumber);
    return pin != null && pin.isNotEmpty;
  }

  // ==================== Migration : correction faille biométrie ====================

  static const String _biometricMigrationDoneKey =
      'biometric_scope_migration_v1_done';

  /// Corrige une faille où l'activation de la biométrie sur un compte
  /// s'appliquait à tous les numéros utilisés sur l'appareil : l'ancien
  /// flag global 'is_biometric_enabled' était réutilisé par n'importe
  /// quel compte, et son PIN se retrouvait mis en cache silencieusement
  /// puis déverrouillable par simple empreinte, sans jamais avoir activé
  /// la biométrie lui-même.
  ///
  /// Ne s'exécute qu'une seule fois : supprime l'ancien flag global et
  /// tous les PIN mis en cache (on ne peut pas distinguer ceux légitimement
  /// activés de ceux qui ont fuité). Chaque compte devra réactiver la
  /// biométrie explicitement dans les réglages.
  static Future<void> migrateLegacyBiometricScope() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_biometricMigrationDoneKey) ?? false) return;

    await prefs.remove('is_biometric_enabled');

    try {
      final all = await _secureStorage.readAll();
      for (final key in all.keys) {
        if (key.startsWith(_securePinPrefix)) {
          await _secureStorage.delete(key: key);
        }
      }
    } catch (e) {
      debugPrint('Erreur purge PIN sécurisés hérités: $e');
    }

    await prefs.setBool(_biometricMigrationDoneKey, true);
    debugPrint('Migration sécurité biométrie effectuée');
  }

  // ==================== FCM Token Management ====================

  static const String _fcmPhoneKey = 'fcm_registered_phone';

  /// Enregistre le numéro de téléphone pour les notifications FCM
  /// Ce numéro est conservé même après déconnexion
  static Future<void> setLastUsedPhoneForFCM(String phoneNumber) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_fcmPhoneKey, phoneNumber);
    debugPrint('FCM: Numéro enregistré pour notifications: $phoneNumber');
  }

  /// Récupère le dernier numéro utilisé pour FCM
  /// Permet de recevoir des notifications même déconnecté
  static Future<String?> getLastUsedPhoneForFCM() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_fcmPhoneKey);
  }
}
