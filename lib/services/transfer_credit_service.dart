// lib/services/transfer_service.dart
import 'dart:convert';
import 'package:dtservices/config/api_client.dart';
import 'package:dtservices/utils/payment_attempt.dart';
import 'package:flutter/foundation.dart';

class TransferService {
  /// Trois issues : réussite, refus du serveur (`error` à afficher) ou
  /// `outcomeUnknown` : coupure, délai, erreur 5xx ou réponse illisible, après
  /// quoi le transfert a pu passer. `error`, s'il accompagne `outcomeUnknown`,
  /// est le message du serveur pour un débit non remboursé.
  Future<Map<String, dynamic>> transferCredit({
    required String senderMsisdn,
    required String receiverMsisdn,
    required double amount,
    required String transactionId,
  }) async {
    try {
      final response = await sendPayment(
        () => ApiClient.post('/air/transfer-credit', {
          'sender_msisdn': senderMsisdn,
          'receiver_msisdn': receiverMsisdn,
          'amount': amount % 1 == 0 ? amount.toInt() : amount,
          'transaction_id': transactionId,
        }),
      );

      // Une erreur du serveur peut survenir après le débit. S'il annonce que le
      // montant a été débité sans être remboursé, c'est son message qu'on
      // affiche.
      final reason = unconfirmedDebitMessage(response);
      if (reason != null ||
          response.statusCode >= 500 ||
          response.statusCode == 408) {
        return {
          'success': false,
          'outcomeUnknown': true,
          if (reason != null) 'error': reason,
        };
      }

      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && isPendingPayment(data)) {
        return {'success': false, 'outcomeUnknown': true};
      }

      if (response.statusCode == 200 && data['success'] != false) {
        return {
          'success': true,
          'message': data['message'] ?? 'Transfert effectué avec succès',
          'data': data,
        };
      } else {
        return {
          'success': false,
          'error': data['erreur'] ?? 'Erreur de transfert',
          'statusCode': response.statusCode,
        };
      }
    } catch (e) {
      debugPrint('Transfert : pas de réponse exploitable: $e');
      return {'success': false, 'outcomeUnknown': true};
    }
  }
}