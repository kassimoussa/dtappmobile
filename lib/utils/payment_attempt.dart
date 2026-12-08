import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Identifiant envoyé avec un paiement (`transaction_id`) pour que le serveur ne
/// le débite qu'une fois.
///
/// L'écran de paiement en garde un : relancé après une issue inconnue (coupure,
/// « en cours »), le même paiement repart avec le même identifiant, et le serveur
/// rejoue sa première réponse au lieu de débiter une seconde fois. Un
/// identifiant neuf à chaque appui annulerait cette protection.
class PaymentAttempt {
  static const _alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
  static final _random = Random.secure();

  String? _id;
  String? _payment;

  /// L'identifiant du paiement décrit par [payment] (destinataire, montant,
  /// offre, code…). Si la description change, c'est un autre paiement.
  String idFor(String payment) {
    if (_id == null || payment != _payment) {
      _payment = payment;
      _id = newId();
    }
    return _id!;
  }

  /// Issue connue (réussite ou refus) : la validation suivante sera un nouveau
  /// paiement.
  void settle() => _id = null;

  /// `dtapp` suivi de lettres et de chiffres, le format attendu par le serveur.
  static String newId() {
    final time = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final suffix =
        List.generate(
          8,
          (_) => _alphabet[_random.nextInt(_alphabet.length)],
        ).join();
    return 'dtapp$time$suffix';
  }
}

/// Réponse « en cours de traitement » (`status: pending`) : ni réussite ni
/// refus, le paiement peut encore aboutir.
bool isPendingPayment(Object? body) =>
    body is Map && body['status'] == 'pending';

/// Nombre de fois qu'un paiement « en cours » est redemandé au serveur.
const maxPendingResends = 3;

@visibleForTesting
Duration pendingResendDelay = const Duration(seconds: 2);

/// Envoie un paiement. Tant que le serveur répond « en cours », la même requête,
/// donc le même `transaction_id`, repart pour obtenir le résultat final. C'est
/// le **seul** cas où un paiement est renvoyé : une coupure, un délai dépassé,
/// un 5xx sans `status` ou un 409 en restent à un envoi.
Future<http.Response> sendPayment(Future<http.Response> Function() send) async {
  var response = await send();
  for (var i = 0; i < maxPendingResends; i++) {
    if (!isPendingPayment(_jsonOf(response))) break;
    await Future<void>.delayed(pendingResendDelay);
    response = await send();
  }
  return response;
}

/// Message du serveur pour un montant débité et non rendu (`rembourse: false`),
/// à afficher tel quel ; sinon `null`. Un tel échec n'est pas un refus, quel que
/// soit le statut HTTP. Le texte d'une autre erreur 5xx n'est pas montré : il
/// peut être technique.
String? unconfirmedDebitMessage(http.Response response) {
  final body = _jsonOf(response);
  if (body is! Map || body['rembourse'] != false) return null;
  final message = body['erreur'];
  return message is String && message.isNotEmpty ? message : null;
}

Object? _jsonOf(http.Response response) {
  try {
    return jsonDecode(response.body);
  } on FormatException {
    return null;
  }
}
