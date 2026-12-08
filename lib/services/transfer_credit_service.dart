// lib/services/transfer_service.dart
import 'dart:convert';
import 'package:dtservices/config/api_client.dart';
import 'package:flutter/foundation.dart';

class TransferService {
  /// Trois issues : réussite, refus du serveur (`error` à afficher) ou
  /// `outcomeUnknown` : coupure, délai, erreur 5xx ou réponse illisible, après
  /// quoi le transfert a pu passer.
  Future<Map<String, dynamic>> transferCredit({
    required String senderMsisdn,
    required String receiverMsisdn,
    required double amount,
  }) async {
    try {
      final response = await ApiClient.post('/air/transfer-credit', {
        'sender_msisdn': senderMsisdn,
        'receiver_msisdn': receiverMsisdn,
        'amount': amount,
      });

      // Une erreur du serveur peut survenir après le débit.
      if (response.statusCode >= 500 || response.statusCode == 408) {
        return {'success': false, 'outcomeUnknown': true};
      }

      final data = jsonDecode(response.body);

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