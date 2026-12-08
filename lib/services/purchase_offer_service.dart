import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/config/app_config.dart';
import 'package:dtservices/utils/payment_attempt.dart';
// lib/services/purchase_offer_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'user_session.dart';

/// Service pour l'achat d'offres
/// L'achat n'a **pas** eu lieu, pour une raison connue : session absente ou
/// refus du serveur (« numéro bénéficiaire suspendu », solde insuffisant…).
/// [message] s'affiche tel quel. Toute autre exception levée par ce service
/// veut dire qu'on ne sait pas si l'achat a abouti (coupure, délai dépassé,
/// réponse illisible) : ne pas la présenter comme un échec certain.
class PurchaseFailed implements Exception {
  const PurchaseFailed(this.message, {this.statusCode});

  final String message;

  /// Statut HTTP du refus ; `null` quand rien n'a été envoyé.
  final int? statusCode;

  @override
  String toString() => message;
}

/// On ne sait pas si l'achat a abouti, et le serveur en donne le motif (« le
/// montant a été débité, contactez le service client ») : [message] s'affiche
/// tel quel.
class PurchaseUnconfirmed implements Exception {
  const PurchaseUnconfirmed(this.message);

  final String message;

  @override
  String toString() => message;
}

class PurchaseOfferService {
  // URL de l'API d'achat d'offres
  static String get baseUrl => '${AppConfig.baseUrl}/air';

  /// Réussite, refus ([PurchaseFailed]) ou issue inconnue (toute autre
  /// exception) : erreur du serveur, qui a pu survenir après le débit, ou achat
  /// encore en cours.
  static Map<String, dynamic> _readPurchase(
    http.Response response,
    String fallback,
  ) {
    final reason = unconfirmedDebitMessage(response);
    if (reason != null) throw PurchaseUnconfirmed(reason);
    if (response.statusCode >= 500 || response.statusCode == 408) {
      throw Exception('Issue inconnue (HTTP ${response.statusCode})');
    }
    final data = jsonDecode(response.body);
    if (response.statusCode != 200) {
      throw PurchaseFailed(
        data['erreur'] ?? fallback,
        statusCode: response.statusCode,
      );
    }
    if (isPendingPayment(data)) {
      throw Exception('Achat encore en cours');
    }
    return data;
  }
  
  /// Achète une offre pour l'utilisateur actuellement connecté
  /// [offerId] : ID de l'offre à acheter (10, 11, 12, 13, 15, 16, 17, 29)
  /// Retourne un map contenant les informations de l'achat
  static Future<Map<String, dynamic>> purchaseOffer(int offerId, {required String transactionId, double? currentBalance}) async {
    try {
      // Vérifier si l'utilisateur est authentifié
      final isAuthenticated = await UserSession.isAuthenticated();
      if (!isAuthenticated) {
        throw const PurchaseFailed('Session expirée. Veuillez vous reconnecter.');
      }
      
      // Récupérer le numéro de téléphone depuis la session
      final phoneNumber = await UserSession.getPhoneNumber();
      
      if (phoneNumber == null || phoneNumber.isEmpty) {
        throw const PurchaseFailed('Aucun utilisateur connecté');
      }
      
      // Nettoyer le numéro de téléphone
      String cleanNumber = phoneNumber.replaceAll(RegExp(r'[^0-9]'), '');
      
      // S'assurer que le numéro contient le préfixe pays si nécessaire
      // (garde le format original selon votre logique existante)
      if (!cleanNumber.startsWith('253')) {
        cleanNumber = '253$cleanNumber';
      }
      
      debugPrint('Achat offre $offerId pour le numéro: $cleanNumber');

      // Faire la requête POST vers l'API
      final headers = await ApiClient.authHeaders();
      final response = await sendPayment(
        () => http.post(
          Uri.parse('$baseUrl/purchase/$cleanNumber'),
          headers: headers,
          body: jsonEncode({
            'offer_id': offerId,
            'transaction_id': transactionId,
            if (currentBalance != null) 'current_balance': currentBalance,
          }),
        ),
      );

      debugPrint('Réponse API achat: ${response.statusCode} - ${response.body}');

      return _readPurchase(response, 'Erreur lors de l\'achat de l\'offre');
    } on PurchaseFailed {
      rethrow;
    } on PurchaseUnconfirmed {
      rethrow;
    } catch (e) {
      debugPrint('Erreur lors de l\'achat de l\'offre: $e');
      throw Exception('Erreur lors de l\'achat de l\'offre: $e');
    }
  }

  /// Achète une offre cadeau pour quelqu'un d'autre
  /// [beneficiaryNumber] : Numéro du bénéficiaire
  /// [offerId] : ID de l'offre à offrir
  static Future<Map<String, dynamic>> purchaseOfferGift(String beneficiaryNumber, int offerId, {required String transactionId, double? currentBalance}) async {
    try {
      // Vérifier si l'utilisateur est authentifié
      final isAuthenticated = await UserSession.isAuthenticated();
      if (!isAuthenticated) {
        throw const PurchaseFailed('Session expirée. Veuillez vous reconnecter.');
      }
      
      // Récupérer le numéro de téléphone du payeur depuis la session
      final payerNumber = await UserSession.getPhoneNumber();
      
      if (payerNumber == null || payerNumber.isEmpty) {
        throw const PurchaseFailed('Aucun utilisateur connecté');
      }
      
      // Nettoyer les numéros de téléphone
      String cleanPayerNumber = payerNumber.replaceAll(RegExp(r'[^0-9]'), '');
      String cleanBeneficiaryNumber = beneficiaryNumber.replaceAll(RegExp(r'[^0-9]'), '');
      
      // S'assurer que les numéros contiennent le préfixe pays si nécessaire
      if (!cleanPayerNumber.startsWith('253')) {
        cleanPayerNumber = '253$cleanPayerNumber';
      }
      if (!cleanBeneficiaryNumber.startsWith('253')) {
        cleanBeneficiaryNumber = '253$cleanBeneficiaryNumber';
      }
      
      debugPrint('Achat cadeau offre $offerId - Payeur: $cleanPayerNumber, Bénéficiaire: $cleanBeneficiaryNumber');

      // Faire la requête POST vers l'API
      final headers = await ApiClient.authHeaders();
      final response = await sendPayment(
        () => http.post(
          Uri.parse('$baseUrl/gift/$cleanPayerNumber'),
          headers: headers,
          body: jsonEncode({
            'beneficiary_msisdn': cleanBeneficiaryNumber,
            'offer_id': offerId,
            'transaction_id': transactionId,
            if (currentBalance != null) 'current_balance': currentBalance,
          }),
        ),
      );

      debugPrint('Réponse API achat cadeau: ${response.statusCode} - ${response.body}');

      return _readPurchase(response, 'Erreur lors de l\'achat cadeau');
    } on PurchaseFailed {
      rethrow;
    } on PurchaseUnconfirmed {
      rethrow;
    } catch (e) {
      debugPrint('Erreur lors de l\'achat cadeau: $e');
      throw Exception('Erreur lors de l\'achat cadeau: $e');
    }
  }
}