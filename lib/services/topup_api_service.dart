import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/utils/payment_attempt.dart';
import 'package:dtservices/config/app_config.dart';
// lib/services/topup_api_service.dart
import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/topup_balance.dart';
import '../exceptions/topup_exception.dart';
import 'persisted_api_cache.dart';

class TopUpApiService {
  // Configuration de l'API
  static String get baseUrl => '${AppConfig.baseUrl}/topup';
  static const Duration _timeout = Duration(seconds: 30);
  static const int _maxRetries = 3;
  static const Duration _retryDelay = Duration(seconds: 1);
  
  // Clés pour le cache (préfixes partagés : la fin de session les efface)
  static const String _cachePrefix = PersistedApiCache.topUpData;
  static const String _cacheTTLPrefix = PersistedApiCache.topUpTtl;
  
  final http.Client _client;
  
  TopUpApiService({http.Client? client}) : _client = client ?? http.Client();
  
  Future<Map<String, String>> _headers() => ApiClient.authHeaders();

  /// Normalise un numéro fixe/mobile au format international (253XXXXXXXX).
  static String _normalize(String number) {
    final clean = number.replaceAll(RegExp(r'\s+'), '');
    return clean.startsWith('253') ? clean : '253$clean';
  }

  /// Corps de requête destiné aux journaux : le code PIN n'y figure jamais.
  static String _loggable(Map<String, dynamic> body) => json.encode({
        ...body,
        if (body.containsKey('pincode')) 'pincode': '***',
      });
  
  /// Récupère les soldes d'un numéro fixe
  Future<TopUpBalanceResponse> getBalances({
    required String msisdn,
    required String isdn,
    bool useCache = true,
  }) async {
    // Validation des entrées
    TopUpValidator.validateMobile(msisdn);
    TopUpValidator.validateFixed(isdn);
    
    final cacheKey = 'balances_${msisdn}_$isdn';
    
    // Vérifier le cache si demandé
    if (useCache) {
      final cachedData = await _getCachedResponse(cacheKey);
      if (cachedData != null) {
        try {
          final cachedResponse = TopUpBalanceResponse.fromJson(cachedData);
          debugPrint('TopUp API - Cache valide - Succès: ${cachedResponse.success}, Soldes: ${cachedResponse.totalBalances}');
          return cachedResponse;
        } catch (e) {
          debugPrint('TopUp API - Cache corrompu pour $cacheKey: $e');
          debugPrint('TopUp API - Données cache: $cachedData');
          // Nettoyer le cache corrompu
          await _clearSpecificCache(cacheKey);
        }
      }
    }
    
    // Préparer la requête
    final requestBody = {
      'msisdn': _normalize(msisdn),
      'isdn': _normalize(isdn),
    };
    
    debugPrint('TopUp API - Consultation soldes: $msisdn -> $isdn');
    debugPrint('TopUp API - URL: $baseUrl/balances');
    debugPrint('TopUp API - Payload: ${json.encode(requestBody)}');
    
    // Lecture : réessayée en cas d'échec réseau
    final response = await _execute(() async {
      return await _client.post(
        Uri.parse('$baseUrl/balances'),
        headers: await _headers(),
        body: json.encode(requestBody),
      ).timeout(_timeout);
    }, retry: true);
    
    // Traiter la réponse
    debugPrint('TopUp API - Statut HTTP: ${response.statusCode}');
    
    if (response.statusCode == 200) {
      final responseData = json.decode(response.body);
      debugPrint('TopUp API - Parsing avec format standard...');
      
      // Mettre en cache la réponse
      if (useCache) {
        await _cacheResponse(cacheKey, responseData, const Duration(minutes: 10));
      }
      
      try {
        final standardResponse = TopUpBalanceResponse.fromJson(responseData);
        debugPrint('TopUp API - Succès: ${standardResponse.success}, Soldes: ${standardResponse.totalBalances}');
        
        if (!standardResponse.success) {
          debugPrint('TopUp API - ÉCHEC: ${standardResponse.message}');
        }
        
        return standardResponse;
      } catch (e) {
        debugPrint('TopUp API - ERREUR PARSING: $e');
        debugPrint('TopUp API - Données problématiques: $responseData');
        rethrow;
      }
    } else {
      debugPrint('TopUp API - Erreur HTTP balances: ${response.statusCode}');
      debugPrint('TopUp API - Corps erreur: ${response.body}');
      
      // Essayer de parser l'erreur pour plus de détails
      try {
        final errorData = json.decode(response.body);
        debugPrint('TopUp API - Erreur parsée: ${errorData['erreur']} - ${errorData['message']}');
        debugPrint('TopUp API - Return code: ${errorData['returnCode']}');
      } catch (e) {
        debugPrint('TopUp API - Impossible de parser l\'erreur: $e');
      }
      
      throw TopUpException.fromResponse(response);
    }
  }

  /// Souscrit à un package TopUp
  Future<TopUpSubscriptionResponse> subscribePackage({
    required String msisdn,
    required String isdn,
    required String packageCode,
    String? pincode,
    String? transactionId,
    double? currentBalance,
    num? packagePrice,
    String? packageName,
    String? packageData,
    String? packageVoice,
    int? packageValidity,
  }) async {
    // Validation des entrées
    TopUpValidator.validateMobile(msisdn);
    TopUpValidator.validateFixed(isdn);

    if (packageCode.isEmpty) {
      throw TopUpException.validationError('Le code du package est requis');
    }

    // Préparer la requête
    final requestBody = <String, dynamic>{
      'msisdn': _normalize(msisdn),
      'isdn': _normalize(isdn),
      'package_code': packageCode,
      if (currentBalance != null) 'current_balance': currentBalance,
      if (packagePrice != null) 'package_price': packagePrice,
      if (packageName != null && packageName.isNotEmpty) 'package_name': packageName,
      if (packageData != null && packageData.isNotEmpty) 'package_data': packageData,
      if (packageVoice != null && packageVoice.isNotEmpty) 'package_voice': packageVoice,
      if (packageValidity != null) 'package_validity': packageValidity,
    };

    // Ajouter les paramètres optionnels
    if (pincode != null && pincode.isNotEmpty) {
      requestBody['pincode'] = pincode;
    }
    
    if (transactionId != null && transactionId.isNotEmpty) {
      requestBody['transaction_id'] = transactionId;
    } else {
      // Générer un ID de transaction automatiquement
      requestBody['transaction_id'] = PaymentAttempt.newId();
    }
    
    debugPrint('TopUp API - Souscription package: $msisdn -> $isdn ($packageCode)');
    debugPrint('TopUp API - URL: $baseUrl/subscribe-package');
    debugPrint('TopUp API - Payload: ${_loggable(requestBody)}');
    
    // Paiement : envoyé une seule fois, puis redemandé seulement tant que le
    // serveur le dit « en cours ».
    final response = await sendPayment(
      () => _execute(() async {
        return await _client.post(
          Uri.parse('$baseUrl/subscribe-package'),
          headers: await _headers(),
          body: json.encode(requestBody),
        ).timeout(_timeout);
      }, retry: false),
    );
    
    // Traiter la réponse
    debugPrint('TopUp API - Statut HTTP: ${response.statusCode}');
    
    if (response.statusCode == 200) {
      final responseData = json.decode(response.body);
      debugPrint('TopUp API - Parsing souscription avec format standard...');
      if (isPendingPayment(responseData)) {
        throw TopUpException.pendingOperation();
      }
      
      try {
        final subscriptionResponse = TopUpSubscriptionResponse.fromJson(responseData);
        debugPrint('TopUp API - Souscription: Succès=${subscriptionResponse.success}, Transaction=${subscriptionResponse.transactionId}');
        
        if (!subscriptionResponse.success) {
          debugPrint('TopUp API - ÉCHEC souscription: ${subscriptionResponse.message}');
        }
        
        return subscriptionResponse;
      } catch (e) {
        debugPrint('TopUp API - ERREUR PARSING souscription: $e');
        debugPrint('TopUp API - Données problématiques: $responseData');
        rethrow;
      }
    } else {
      debugPrint('TopUp API - Erreur HTTP souscription: ${response.statusCode} - ${response.body}');
      throw TopUpException.fromResponse(response);
    }
  }

  /// Vérifie le statut d'un numéro fixe pour la recharge
  Future<Map<String, dynamic>> getStatusForRecharge({
    required String isdn,
  }) async {
    // Validation des entrées
    TopUpValidator.validateFixed(isdn);
    
    // Préparer la requête
    final requestBody = {
      'isdn': _normalize(isdn),
    };
    
    debugPrint('TopUp API - Vérification statut: $isdn');
    debugPrint('TopUp API - URL: $baseUrl/status');
    debugPrint('TopUp API - Payload: ${json.encode(requestBody)}');
    
    // Lecture : réessayée en cas d'échec réseau
    final response = await _execute(() async {
      return await _client.post(
        Uri.parse('$baseUrl/status'),
        headers: await _headers(),
        body: json.encode(requestBody),
      ).timeout(_timeout);
    }, retry: true);
    
    // Traiter la réponse
    debugPrint('TopUp API - Statut HTTP: ${response.statusCode}');
    
    if (response.statusCode == 200) {
      final responseData = json.decode(response.body);
      debugPrint('TopUp API - Parsing statut avec format standard...');
      
      try {
        debugPrint('TopUp API - Réponse statut complète: ${json.encode(responseData)}');
        debugPrint('TopUp API - Statut: ${responseData['status']?['eligible']} - ${responseData['status']?['status_text']}');
        debugPrint('TopUp API - Return code: ${responseData['return_code']} - ${responseData['description']}');
        return responseData;
      } catch (e) {
        debugPrint('TopUp API - ERREUR PARSING statut: $e');
        debugPrint('TopUp API - Données problématiques: $responseData');
        rethrow;
      }
    } else {
      debugPrint('TopUp API - Erreur HTTP statut: ${response.statusCode} - ${response.body}');
      throw TopUpException.fromResponse(response);
    }
  }

  /// Recharge un compte fixe avec un montant depuis le mobile
  Future<Map<String, dynamic>> rechargeAccount({
    required String msisdn,
    required String isdn,
    required double amount,
    String? pincode,
    String? transactionId,
  }) async {
    // Validation des entrées
    TopUpValidator.validateMobile(msisdn);
    TopUpValidator.validateFixed(isdn);
    TopUpValidator.validateAmount(amount);
    
    // Préparer la requête
    final requestBody = {
      'msisdn': _normalize(msisdn),
      'isdn': _normalize(isdn),
      // Le serveur n'accepte qu'un montant entier.
      'amount': amount % 1 == 0 ? amount.toInt() : amount,
    };
    
    // Ajouter les paramètres optionnels
    if (pincode != null && pincode.isNotEmpty) {
      requestBody['pincode'] = pincode;
    }
    
    if (transactionId != null && transactionId.isNotEmpty) {
      requestBody['transaction_id'] = transactionId;
    } else {
      // Générer un ID de transaction automatiquement
      requestBody['transaction_id'] = PaymentAttempt.newId();
    }
    
    debugPrint('TopUp API - Recharge compte: $msisdn -> $isdn (${amount.toStringAsFixed(0)} DJF)');
    debugPrint('TopUp API - URL: $baseUrl/recharge-account');
    debugPrint('TopUp API - Payload: ${_loggable(requestBody)}');
    
    // Paiement : envoyé une seule fois, puis redemandé seulement tant que le
    // serveur le dit « en cours ».
    final response = await sendPayment(
      () => _execute(() async {
        return await _client.post(
          Uri.parse('$baseUrl/recharge-account'),
          headers: await _headers(),
          body: json.encode(requestBody),
        ).timeout(_timeout);
      }, retry: false),
    );
    
    // Traiter la réponse
    debugPrint('TopUp API - Statut HTTP: ${response.statusCode}');
    
    if (response.statusCode == 200) {
      final responseData = json.decode(response.body);
      debugPrint('TopUp API - Parsing recharge avec format standard...');
      if (isPendingPayment(responseData)) {
        throw TopUpException.pendingOperation();
      }
      
      try {
        debugPrint('TopUp API - Recharge: Succès=${responseData['success']}, Transaction=${responseData['transaction_id']}');
        debugPrint('TopUp API - Impact compte: ${responseData['account_impact']}');
        return responseData;
      } catch (e) {
        debugPrint('TopUp API - ERREUR PARSING recharge: $e');
        debugPrint('TopUp API - Données problématiques: $responseData');
        rethrow;
      }
    } else {
      debugPrint('TopUp API - Erreur HTTP recharge: ${response.statusCode} - ${response.body}');
      throw TopUpException.fromResponse(response);
    }
  }

  /// Récupère les packages disponibles pour un numéro fixe
  Future<TopUpPackageResponse> getPackages({
    required String msisdn,
    required String isdn,
    required int type,
    bool useCache = true,
  }) async {
    // Validation des entrées
    TopUpValidator.validateMobile(msisdn);
    TopUpValidator.validateFixed(isdn);
    
    // Valider le type (1 = souscription voix, 2 = souscription données, 4 = package données, 6 = package voix)
    if (type != 1 && type != 2 && type != 4 && type != 6) {
      throw TopUpException.validationError('Type invalide. Utilisez 1 (souscription voix), 2 (souscription données), 4 (package données) ou 6 (package voix)');
    }
    
    final cacheKey = 'packages_${msisdn}_${isdn}_$type';
    
    // Vérifier le cache si demandé
    if (useCache) {
      final cachedData = await _getCachedResponse(cacheKey);
      if (cachedData != null) {
        try {
          final cachedResponse = TopUpPackageResponse.fromJson(cachedData);
          debugPrint('TopUp API - Cache packages valide - Succès: ${cachedResponse.success}, Packages: ${cachedResponse.totalPackages}');
          return cachedResponse;
        } catch (e) {
          debugPrint('TopUp API - Cache packages corrompu pour $cacheKey: $e');
          debugPrint('TopUp API - Données cache: $cachedData');
          // Nettoyer le cache corrompu
          await _clearSpecificCache(cacheKey);
        }
      }
    }
    
    // Préparer la requête
    final requestBody = {
      'msisdn': _normalize(msisdn),
      'isdn': _normalize(isdn),
      'type': type,
    };
    
    debugPrint('TopUp API - Consultation packages: $msisdn -> $isdn (type: $type)');
    debugPrint('TopUp API - URL: $baseUrl/packages');
    debugPrint('TopUp API - Payload: ${json.encode(requestBody)}');
    
    // Lecture : réessayée en cas d'échec réseau
    final response = await _execute(() async {
      return await _client.post(
        Uri.parse('$baseUrl/packages'),
        headers: await _headers(),
        body: json.encode(requestBody),
      ).timeout(_timeout);
    }, retry: true);
    
    // Traiter la réponse
    debugPrint('TopUp API - Statut HTTP: ${response.statusCode}');
    
    if (response.statusCode == 200) {
      final responseData = json.decode(response.body);
      debugPrint('TopUp API - Parsing packages avec format standard...');
      
      // Mettre en cache la réponse (5 minutes pour les packages)
      if (useCache) {
        await _cacheResponse(cacheKey, responseData, const Duration(minutes: 5));
      }
      
      try {
        final packageResponse = TopUpPackageResponse.fromJson(responseData);
        debugPrint('TopUp API - Succès: ${packageResponse.success}, Packages: ${packageResponse.totalPackages}');
        
        if (!packageResponse.success) {
          debugPrint('TopUp API - ÉCHEC packages: ${packageResponse.message}');
        }
        
        return packageResponse;
      } catch (e) {
        debugPrint('TopUp API - ERREUR PARSING packages: $e');
        debugPrint('TopUp API - Données problématiques: $responseData');
        rethrow;
      }
    } else {
      // 404 + returnCode 453 = aucun package applicable → résultat vide, pas une exception
      if (response.statusCode == 404) {
        try {
          final errorData = json.decode(response.body) as Map<String, dynamic>;
          final status = errorData['status'] as Map<String, dynamic>?;
          final canGet = status?['can_get_packages'] ?? true;

          final msg = status?['message'] as String?
              ?? errorData['erreur'] as String?
              ?? 'Aucun package disponible';

          if (!canGet) {
            debugPrint('TopUp API - Aucun package disponible (returnCode: ${errorData['returnCode']})');

            return TopUpPackageResponse(
              success: false,
              message: msg,
              msisdn: msisdn,
              isdn: isdn,
              type: type,
              typeDescription: '',
              returnCode: errorData['returnCode']?.toString() ?? '404',
              description: msg,
              packages: [],
              totalPackages: 0,
              summary: TopUpPackageSummary(
                totalPackages: 0,
                categories: {},
                priceRange: TopUpPriceRange(min: 0, max: 0, average: 0),
                affordablePackages: 0,
              ),
              details: TopUpPackageDetails(
                msisdn: msisdn,
                isdn: isdn,
                type: type,
                requestTime: '',
                totalPackages: 0,
                backendApi: '',
              ),
            );
          }
        } catch (_) {}
      }

      throw TopUpException.fromResponse(response);
    }
  }

  /// Exécute une requête. [retry] n'est vrai que pour les **lectures** : un
  /// paiement n'est envoyé qu'une fois, car après une coupure ou un délai
  /// dépassé on ignore s'il est arrivé au serveur.
  Future<http.Response> _execute(
    Future<http.Response> Function() operation, {
    required bool retry,
  }) async {
    final maxAttempts = retry ? _maxRetries : 1;
    int attempts = 0;
    Exception? lastError;
    
    while (attempts < maxAttempts) {
      attempts++;
      
      try {
        return await operation();
      } catch (e) {
        lastError = e is Exception ? e : Exception(e.toString());
        
        // Toujours un échec de transport (un refus du serveur est une réponse,
        // pas une exception). L'attente laisse à la sonde le temps de changer
        // d'hôte.
        if (attempts < maxAttempts) {
          debugPrint('TopUp API - Tentative $attempts/$maxAttempts échouée: $e');
          await Future.delayed(_retryDelay * attempts);
        }
      }
    }
    
    // Gérer les différents types d'erreurs
    if (lastError is TimeoutException) {
      throw TopUpException.timeoutError();
    } else if (lastError.toString().contains('SocketException') || 
               lastError.toString().contains('HttpException')) {
      throw TopUpException.networkError('Problème de connexion réseau');
    } else {
      throw lastError!;
    }
  }

  /// Récupère une réponse mise en cache
  Future<Map<String, dynamic>?> _getCachedResponse(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final cacheKey = '$_cachePrefix$key';
      final ttlKey = '$_cacheTTLPrefix$key';
      
      // Vérifier si le cache existe
      if (!prefs.containsKey(cacheKey) || !prefs.containsKey(ttlKey)) {
        return null;
      }
      
      // Vérifier l'expiration
      final ttl = prefs.getInt(ttlKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      
      if (ttl < now) {
        // Cache expiré, le supprimer
        await prefs.remove(cacheKey);
        await prefs.remove(ttlKey);
        return null;
      }
      
      // Récupérer et décoder
      final cachedJson = prefs.getString(cacheKey);
      if (cachedJson == null) return null;
      
      debugPrint('TopUp API - Cache hit pour: $key');
      return json.decode(cachedJson) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('TopUp API - Erreur cache: $e');
      return null;
    }
  }
  
  /// Met en cache une réponse
  Future<void> _cacheResponse(
    String key,
    Map<String, dynamic> data,
    Duration ttl,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final expiryTime = DateTime.now().add(ttl).millisecondsSinceEpoch;
      
      final cacheKey = '$_cachePrefix$key';
      final ttlKey = '$_cacheTTLPrefix$key';
      
      await prefs.setString(cacheKey, json.encode(data));
      await prefs.setInt(ttlKey, expiryTime);
      
      debugPrint('TopUp API - Mise en cache: $key (TTL: ${ttl.inMinutes}min)');
    } catch (e) {
      debugPrint('TopUp API - Erreur mise en cache: $e');
    }
  }
  
  /// Vide le cache TopUp
  Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final keys = prefs.getKeys();
      final cacheKeys = keys.where(
        (key) => key.startsWith(_cachePrefix) || key.startsWith(_cacheTTLPrefix)
      );
      
      for (var key in cacheKeys) {
        await prefs.remove(key);
      }
      
      debugPrint('TopUp API - Cache vidé');
    } catch (e) {
      debugPrint('TopUp API - Erreur vidage cache: $e');
    }
  }

  /// Vide une entrée spécifique du cache
  Future<void> _clearSpecificCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final cacheKey = '$_cachePrefix$key';
      final ttlKey = '$_cacheTTLPrefix$key';
      
      await prefs.remove(cacheKey);
      await prefs.remove(ttlKey);
      
      debugPrint('TopUp API - Cache nettoyé pour: $key');
    } catch (e) {
      debugPrint('TopUp API - Erreur nettoyage cache: $e');
    }
  }
  
  /// Vérifie si l'API est disponible
  Future<bool> isApiAvailable() async {
    try {
      final response = await _client.get(
        Uri.parse('$baseUrl/health'),
        headers: await _headers(),
      ).timeout(const Duration(seconds: 10));
      
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }
  
  /// Ferme le client HTTP
  void dispose() {
    _client.close();
  }
}

// Singleton pour faciliter l'utilisation
class TopUpApi {
  static TopUpApiService? _instance;
  
  static TopUpApiService get instance {
    _instance ??= TopUpApiService();
    return _instance!;
  }
  
  static void dispose() {
    _instance?.dispose();
    _instance = null;
  }
}