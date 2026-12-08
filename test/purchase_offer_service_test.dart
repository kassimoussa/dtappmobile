import 'dart:convert';

import 'package:dtservices/services/purchase_offer_service.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un refus du serveur (échec certain) ne doit pas ressembler à une coupure
/// (issue inconnue) : l'écran n'affiche pas le même message.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await UserSession.clearSession();
    await UserSession.createSession('25377000000', sessionToken: 'tok');
  });

  Future<T> withBackend<T>(
    Future<T> Function() call,
    Future<http.Response> Function(http.Request) backend,
  ) => http.runWithClient(call, () => MockClient(backend));

  http.Response json(Object body, int status) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  final calls = <String, Future<Map<String, dynamic>> Function()>{
    'achat cadeau':
        () => PurchaseOfferService.purchaseOfferGift(
          '77111111',
          10,
          transactionId: 'dtapptest',
        ),
    'achat pour soi':
        () => PurchaseOfferService.purchaseOffer(10, transactionId: 'dtapptest'),
  };

  for (final entry in calls.entries) {
    group(entry.key, () {
      test('refus du serveur : PurchaseFailed avec son message, sans enrobage',
          () async {
        final future = withBackend(
          entry.value,
          (_) async =>
              json({'erreur': 'Le numero beneficiaire est suspendu'}, 400),
        );

        await expectLater(
          future,
          throwsA(
            isA<PurchaseFailed>().having(
              (e) => e.message,
              'message',
              'Le numero beneficiaire est suspendu',
            ),
          ),
        );
      });

      test('coupure réseau : pas un PurchaseFailed (issue inconnue)', () async {
        final future = withBackend(
          entry.value,
          (_) async => throw http.ClientException('Connection closed'),
        );

        await expectLater(
          future,
          throwsA(
            allOf(isA<Exception>(), isNot(isA<PurchaseFailed>())),
          ),
        );
      });

      test('réponse illisible : pas un PurchaseFailed (issue inconnue)',
          () async {
        final future = withBackend(
          entry.value,
          (_) async => http.Response('<html>502</html>', 502),
        );

        await expectLater(future, throwsA(isNot(isA<PurchaseFailed>())));
      });

      test('pas de session : PurchaseFailed, aucune requête envoyée', () async {
        await UserSession.clearSession();
        var requests = 0;

        final future = withBackend(entry.value, (_) async {
          requests++;
          return json({'succes': true}, 200);
        });

        await expectLater(future, throwsA(isA<PurchaseFailed>()));
        expect(requests, 0);
      });

      test('succès : la réponse est renvoyée', () async {
        final result = await withBackend(
          entry.value,
          (_) async => json({'succes': true, 'message': 'ok'}, 200),
        );

        expect(result['succes'], isTrue);
      });
    });
  }
}
