import 'dart:async';
import 'dart:io';

import 'package:dtservices/config/app_config.dart';
import 'package:dtservices/config/failover_http_client.dart';
import 'package:dtservices/services/purchase_offer_service.dart';
import 'package:dtservices/services/refill_service.dart';
import 'package:dtservices/services/topup_api_service.dart';
import 'package:dtservices/services/transfer_credit_service.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un paiement ne part qu'**une fois** : après une coupure, personne ne sait si
/// le serveur l'a reçu, et le renvoyer peut débiter deux fois.
///
/// Les services sont appelés comme dans l'app (client à bascule compris), face à
/// un serveur qui échoue ; on compte ce qu'il reçoit.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.resetForTest();
    await UserSession.clearSession();
    await UserSession.createSession('25377000000', sessionToken: 'tok');
  });

  /// Les écritures reçues pendant [operation] quand chaque requête finit sur
  /// [failure]. Les sondes (`GET`) ne comptent pas.
  Future<List<String>> sendsDuring(
    Future<Object?> Function() operation,
    Object failure,
  ) async {
    final sends = <String>[];
    final server = MockClient((request) async {
      if (request.method != 'GET') {
        sends.add('${request.url.host}${request.url.path}');
      }
      throw failure;
    });

    await http.runWithClient(() async {
      try {
        await operation();
      } catch (_) {
        // L'échec est attendu : seul le nombre d'envois est vérifié ici.
      }
      await pumpEventQueue();
    }, () => BackendFailoverClient(inner: server));

    return sends;
  }

  final payments = <String, Future<Object?> Function()>{
    'transfert de crédit':
        () => TransferService().transferCredit(
          senderMsisdn: '25377000000',
          receiverMsisdn: '25377111111',
          amount: 500,
          transactionId: 'dtapptest',
        ),
    'achat de forfait':
        () => PurchaseOfferService.purchaseOffer(10, transactionId: 'dtapptest'),
    'achat de forfait cadeau':
        () => PurchaseOfferService.purchaseOfferGift(
          '77111111',
          10,
          transactionId: 'dtapptest',
        ),
    'recharge par code':
        () => RefillService.processRefillCode(
          phoneNumber: '77000000',
          voucherCode: '123456789012',
          transactionId: 'dtapptest',
        ),
    'recharge cadeau':
        () => RefillService.processGiftRefill(
          payerMsisdn: '77000000',
          beneficiaryMsisdn: '77111111',
          voucherCode: '123456789012',
          transactionId: 'dtapptest',
        ),
    'recharge du fixe':
        () => TopUpApiService().rechargeAccount(
          msisdn: '77000000',
          isdn: '21000000',
          amount: 500,
        ),
    'souscription d\'un pack fixe':
        () => TopUpApiService().subscribePackage(
          msisdn: '77000000',
          isdn: '21000000',
          packageCode: 'PACK',
        ),
  };

  final failures = <String, Object>{
    'connexion coupée après l\'envoi': http.ClientException(
      'Connection closed before full header was received',
    ),
    'erreur de socket': const SocketException('Connection reset by peer'),
    'délai dépassé': TimeoutException('pas de réponse'),
  };

  for (final payment in payments.entries) {
    for (final failure in failures.entries) {
      test('${payment.key}, ${failure.key} : un seul envoi', () async {
        final sends = await sendsDuring(payment.value, failure.value);

        expect(sends, hasLength(1), reason: sends.join('\n'));
      });
    }
  }

  testWidgets('une lecture TopUp, elle, est toujours réessayée', (
    tester,
  ) async {
    var attempts = 0;
    final api = TopUpApiService(
      client: MockClient((request) async {
        attempts++;
        if (attempts < 3) {
          throw http.ClientException('Connection closed');
        }
        return http.Response('{"status":{}}', 200);
      }),
    );

    Map<String, dynamic>? result;
    unawaited(
      api.getStatusForRecharge(isdn: '21000000').then((r) => result = r),
    );
    // Les attentes entre tentatives (1 s puis 2 s) laissent à la sonde le temps
    // de changer d'hôte.
    await tester.pump(const Duration(milliseconds: 500));
    expect(attempts, 1, reason: 'pas de rejeu immédiat');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 3));

    expect(attempts, 3);
    expect(result, isNotNull);
  });
}
