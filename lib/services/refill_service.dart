import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/config/app_config.dart';
import 'package:dtservices/utils/payment_attempt.dart';
// lib/services/refill_service.dart
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:dtservices/models/refill_models.dart';

class RefillService {
  static String get _baseUrl => '${AppConfig.baseUrl}/air/refill/voucher';
  static String get _giftUrl => '${AppConfig.baseUrl}/air/refill/gift';
  static const Duration _timeout = Duration(seconds: 30);

  /// Effectue une recharge avec un code voucher
  /// 
  /// [phoneNumber] : Le numéro de téléphone (format: 77XXXXXX ou 25377XXXXXX)
  /// [voucherCode] : Le code de recharge à 12 chiffres
  /// 
  /// Returns [RefillResponse] si succès
  /// Throws [RefillException] si erreur
  static Future<RefillResponse> processRefillCode({
    required String phoneNumber,
    required String voucherCode,
    required String transactionId,
  }) async {
    final msisdn = _cleanPhoneNumber(phoneNumber);
    final code = _cleanVoucherCode(voucherCode);
    _validateInputs(msisdn, code);

    return _send(_baseUrl, {
      'msisdn': msisdn,
      'voucher_code': code,
      'transaction_id': transactionId,
      'request_details': true,
      'request_account_before': true,
      'request_account_after': true,
    });
  }

  /// Recharge le numéro d'un AUTRE abonné (« recharge cadeau ») via un voucher.
  ///
  /// ⚠️ Ne pas utiliser [processRefillCode] pour un tiers : cet endpoint-là
  /// applique un contrôle de propriété et renvoie un 403.
  ///
  /// [payerMsisdn] : titulaire du token (celui qui paye)
  /// [beneficiaryMsisdn] : numéro rechargé (doit différer du payeur)
  static Future<RefillResponse> processGiftRefill({
    required String payerMsisdn,
    required String beneficiaryMsisdn,
    required String voucherCode,
    required String transactionId,
  }) async {
    final payer = _cleanPhoneNumber(payerMsisdn);
    final beneficiary = _cleanPhoneNumber(beneficiaryMsisdn);
    final code = _cleanVoucherCode(voucherCode);

    _validateInputs(payer, code);
    _validateInputs(beneficiary, code);

    // Le serveur impose `different:msisdn` : on vérifie avant l'appel pour un
    // message clair (les formats 77XXXXXX et 25377XXXXXX sont normalisés).
    if (_localPart(payer) == _localPart(beneficiary)) {
      throw RefillException(
        code: -104,
        message: 'Le bénéficiaire doit être différent de votre numéro',
      );
    }

    return _send(_giftUrl, {
      'msisdn': payer,
      'beneficiary_msisdn': beneficiary,
      'voucher_code': code,
      'transaction_id': transactionId,
      'refill_type': 2,
      'selected_option': 1,
      'request_details': true,
      'request_account_before': true,
      'request_account_after': true,
    });
  }

  /// Envoi commun aux deux variantes (recharge perso / cadeau).
  static Future<RefillResponse> _send(
    String url,
    Map<String, dynamic> requestBody,
  ) async {
    try {
      if (kDebugMode) {
        // Le code de recharge vaut de l'argent : jamais en clair, et rien de
        // ceci n'est écrit dans les journaux d'une version release.
        debugPrint(
          'Recharge → $url '
          '${jsonEncode({...requestBody, 'voucher_code': '***'})}',
        );
      }

      // Faire la requête HTTP POST
      final headers = await ApiClient.authHeaders();
      final response = await sendPayment(
        () => http
            .post(
              Uri.parse(url),
              headers: headers,
              body: jsonEncode(requestBody),
            )
            .timeout(_timeout),
      );

      if (kDebugMode) {
        debugPrint('Recharge ← HTTP ${response.statusCode} ${response.body}');
      }

      // Vérifier le status code
      if (response.statusCode == 404) {
        throw RefillException(
          code: -404,
          message: 'Route API non trouvée',
        );
      }

      if (response.statusCode != 200) {
        // Essayer de parser le body pour avoir plus d'infos sur l'erreur
        String errorMessage = 'Erreur HTTP: ${response.statusCode}';
        // La réponse d'AIR transmise : un refus certain, même en 500.
        var hasAirAnswer = false;
        try {
          final errorData = jsonDecode(response.body) as Map<String, dynamic>;
          if (errorData.containsKey('message_reponse')) {
            errorMessage = errorData['message_reponse'];
            hasAirAnswer = true;
          } else if (errorData.containsKey('message')) {
            errorMessage = errorData['message'];
          } else if (errorData.containsKey('erreur')) {
            errorMessage = errorData['erreur'];
          } else if (errorData.containsKey('errors')) {
            errorMessage = 'Erreurs de validation: ${errorData['errors']}';
          }
        } catch (e) {
          // Réponse illisible : on garde le message basique.
          errorMessage = 'Erreur ${response.statusCode}';
        }
        
        throw RefillException(
          code: response.statusCode,
          message: errorMessage,
          isOutcomeUnknown:
              response.statusCode == 408 ||
              (response.statusCode >= 500 && !hasAirAnswer),
        );
      }

      // Parser la réponse
      final responseData = jsonDecode(response.body) as Map<String, dynamic>;
      if (isPendingPayment(responseData)) {
        throw RefillException(
          code: -4,
          message: 'Recharge en cours',
          isOutcomeUnknown: true,
        );
      }

      final refillResponse = RefillResponse.fromJson(responseData);

      // Vérifier si la requête a réussi
      if (refillResponse.isSuccess) {
        return refillResponse;
      } else {
        throw RefillException(
          code: refillResponse.codeReponse,
          message: refillResponse.messageReponse,
          transactionId: refillResponse.transactionId,
        );
      }
    } on RefillException {
      // Re-lancer les exceptions de recharge
      rethrow;
    } on SocketException catch (e) {
      debugPrint('SocketException: ${e.message}');
      throw RefillException(
        code: -1,
        message: 'Impossible de se connecter au serveur',
        isOutcomeUnknown: true,
      );
    } on TimeoutException catch (e) {
      debugPrint('TimeoutException: ${e.message}');
      throw RefillException(
        code: -1,
        message: 'Délai d\'attente dépassé',
        isOutcomeUnknown: true,
      );
    } on http.ClientException catch (e) {
      debugPrint('ClientException: ${e.message}');
      throw RefillException(
        code: -1,
        message: 'Erreur de connexion: ${e.message}',
        isOutcomeUnknown: true,
      );
    } on FormatException catch (e) {
      debugPrint('FormatException: ${e.message}');
      throw RefillException(
        code: -2,
        message: 'Erreur de format de réponse',
        isOutcomeUnknown: true,
      );
    } catch (e, stackTrace) {
      debugPrint('Exception générale: $e');
      debugPrint('StackTrace: $stackTrace');
      throw RefillException(
        code: -3,
        message: 'Erreur inattendue: $e',
        isOutcomeUnknown: true,
      );
    }
  }

  /// Nettoie le numéro de téléphone pour le format API
  static String _cleanPhoneNumber(String phoneNumber) {
    // Enlever tous les espaces, tirets, parenthèses
    String cleaned = phoneNumber.replaceAll(RegExp(r'[\s\-\(\)]'), '');
    
    // Selon le fichier de test, l'API accepte 77XXXXXX et 25377XXXXXX
    // Si le numéro commence par 77, le garder tel quel
    if (cleaned.startsWith('77') && cleaned.length == 8) {
      return cleaned;
    }
    // Si le numéro commence par 002537, enlever les "00"
    else if (cleaned.startsWith('002537')) {
      return cleaned.substring(2); // 002537XXXXXX -> 25377XXXXXX
    }
    // Si le numéro commence par 25377, le garder tel quel
    else if (cleaned.startsWith('25377')) {
      return cleaned;
    }
    
    return cleaned;
  }

  /// Partie locale du MSISDN (sans indicatif 253) — permet de comparer deux
  /// numéros saisis dans des formats différents.
  static String _localPart(String msisdn) =>
      msisdn.startsWith('253') ? msisdn.substring(3) : msisdn;

  /// Nettoie le code voucher
  static String _cleanVoucherCode(String voucherCode) {
    return voucherCode.replaceAll(RegExp(r'[\s\-]'), '');
  }

  /// Valide les paramètres d'entrée
  static void _validateInputs(String phoneNumber, String voucherCode) {
    // Validation du numéro de téléphone
    if (phoneNumber.isEmpty) {
      throw RefillException(
        code: -100,
        message: 'Numéro de téléphone requis',
      );
    }

    // Accepter les formats 77XXXXXX et 25377XXXXXX comme dans le fichier de test
    if (!RegExp(r'^(77\d{6}|25377\d{6})$').hasMatch(phoneNumber)) {
      throw RefillException(
        code: -101,
        message: 'Format de numéro invalide. Utilisez 77XXXXXX ou 25377XXXXXX',
      );
    }

    // Validation du code voucher
    if (voucherCode.isEmpty) {
      throw RefillException(
        code: -102,
        message: 'Code de recharge requis',
      );
    }

    if (!RegExp(r'^\d{12}$').hasMatch(voucherCode)) {
      throw RefillException(
        code: -103,
        message: 'Le code de recharge doit contenir exactement 12 chiffres',
      );
    }
  }

  /// Méthode utilitaire pour obtenir le nouveau solde depuis la réponse
  static double? getNewBalanceFromResponse(RefillResponse response) {
    if (response.accountAfter?.balance != null) {
      try {
        return double.parse(response.accountAfter!.balance!) / 100;
      } catch (e) {
        return null;
      }
    }
    return null;
  }

  /// Méthode utilitaire pour obtenir le montant rechargé depuis la réponse
  static double? getRefillAmountFromResponse(RefillResponse response) {
    if (response.balanceEvolution?.increase != null) {
      try {
        return response.balanceEvolution!.increase! / 100;
      } catch (e) {
        return null;
      }
    }
    return null;
  }
}