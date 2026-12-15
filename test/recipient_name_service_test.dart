import 'dart:async';
import 'dart:convert';

import 'package:dtservices/services/recent_recipients_service.dart';
import 'package:dtservices/services/recipient_name_cache.dart';
import 'package:dtservices/services/recipient_name_service.dart';
import 'package:dtservices/services/user_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = '25377000000';
const _token = 'tok-1234567890';

Future<void> _startSession() async {
  SharedPreferences.setMockInitialValues({});
  await UserSession.clearSession();
  await UserSession.createSession(_phone, sessionToken: _token);
}

http.Response _json(int status, Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response _name(Object? name) => _json(200, {
  'status': 'success',
  'data': {'name': name},
});

/// Joue [RecipientNameService.lookup] contre un serveur simulé et renvoie le
/// nom obtenu avec les requêtes reçues.
Future<(String?, List<http.Request>)> _lookup(
  String number,
  Future<http.Response> Function(http.Request request) handler,
) async {
  final sent = <http.Request>[];
  final name = await http.runWithClient(
    () => RecipientNameService.lookup(number),
    () => MockClient((request) {
      sent.add(request);
      return handler(request);
    }),
  );
  return (name, sent);
}

void main() {
  setUp(() async {
    RecipientNameService.clock = DateTime.now;
    RecipientNameCache.clear();
    await _startSession();
  });

  group('requête', () {
    test('POST /mobile/recipient-name avec le jeton et le numéro', () async {
      final (name, sent) = await _lookup(
        '77166677',
        (_) async => _name('Moussa A.'),
      );

      expect(name, 'Moussa A.');
      expect(sent, hasLength(1));
      final request = sent.single;
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/api/mobile/recipient-name'));
      expect(request.headers['Authorization'], 'Bearer $_token');
      expect(jsonDecode(request.body), {'msisdn': '77166677'});
      // Le numéro d'un tiers n'a rien à faire dans l'URL (journaux serveur).
      expect(request.url.query, isEmpty);
      expect(request.url.toString(), isNot(contains('77166677')));
    });

    test('un numéro en 253 est envoyé en 8 chiffres', () async {
      final (_, sent) = await _lookup(
        '253 77 16 66 77',
        (_) async => _name(null),
      );

      expect(jsonDecode(sent.single.body), {'msisdn': '77166677'});
    });
  });

  group('réponses', () {
    test('le nom est rendu sans espaces autour', () async {
      final (name, _) = await _lookup(
        '77166677',
        (_) async => _name('  Jean-Pierre D. '),
      );

      expect(name, 'Jean-Pierre D.');
    });

    test('name null : rien à montrer', () async {
      final (name, _) = await _lookup('77166677', (_) async => _name(null));

      expect(name, isNull);
    });

    test('un nom vide ou qui n\'est pas du texte donne null', () async {
      for (final value in [
        '',
        '   ',
        42,
        true,
        <String>['Moussa'],
      ]) {
        RecipientNameCache.clear();
        final (name, _) = await _lookup('77166677', (_) async => _name(value));

        expect(name, isNull, reason: '$value');
      }
    });

    test(
      'une réponse qui n\'est pas « success » ou sans data donne null',
      () async {
        final bodies = <Map<String, Object?>>[
          {
            'status': 'error',
            'data': {'name': 'Moussa A.'},
          },
          {'status': 'success'},
          {'status': 'success', 'data': 'Moussa A.'},
          {'status': 'success', 'data': <String, Object?>{}},
        ];
        for (final body in bodies) {
          RecipientNameCache.clear();
          final (name, _) = await _lookup(
            '77166677',
            (_) async => _json(200, body),
          );

          expect(name, isNull, reason: '$body');
        }
      },
    );

    test('un corps illisible donne null, sans exception', () async {
      final (name, _) = await _lookup(
        '77166677',
        (_) async => http.Response('<html>oups</html>', 200),
      );

      expect(name, isNull);
    });

    test(
      'tout code autre que 200 donne null, même avec un nom dans le corps',
      () async {
        for (final status in [201, 204, 301, 401, 403, 404, 422, 500, 503]) {
          RecipientNameCache.clear();
          final (name, _) = await _lookup(
            '77166677',
            // Corps en tout point semblable à un succès : seul le code compte.
            (_) async => _json(status, {
              'status': 'success',
              'data': {'name': 'Moussa A.'},
            }),
          );

          expect(name, isNull, reason: '$status');
        }
      },
    );

    test('une coupure réseau donne null, sans exception', () async {
      final (name, _) = await _lookup(
        '77166677',
        (_) async => throw http.ClientException('connexion coupée'),
      );

      expect(name, isNull);
    });

    testWidgets('sans réponse au bout de 5 s : null', (tester) async {
      final never = Completer<http.Response>();
      Future<String?>? pending;
      http.runWithClient(
        () => pending = RecipientNameService.lookup('77166677'),
        () => MockClient((_) => never.future),
      );

      String? result = 'pas encore';
      unawaited(pending!.then((v) => result = v));
      await tester.pump(const Duration(seconds: 4));
      expect(result, 'pas encore', reason: 'toujours dans le délai');

      await tester.pump(const Duration(seconds: 2));
      expect(result, isNull);

      // La requête abandonnée finit plus tard : on la termine pour ne laisser
      // aucun délai en attente.
      never.complete(_name('Trop tard'));
      await tester.pump();
    });
  });

  group('aucune requête', () {
    test('numéro invalide', () async {
      for (final number in ['', '123', '7716667', '771666777', 'abcdefgh']) {
        final (name, sent) = await _lookup(number, (_) async => _name('X'));

        expect(name, isNull, reason: number);
        expect(sent, isEmpty, reason: number);
      }
    });

    test('son propre numéro, quel que soit le format', () async {
      for (final number in ['77000000', '25377000000', '77 00 00 00']) {
        final (name, sent) = await _lookup(number, (_) async => _name('Moi'));

        expect(name, isNull, reason: number);
        expect(sent, isEmpty, reason: number);
      }
    });

    test(
      'sans session : pas de requête, donc pas de 401 qui déconnecte',
      () async {
        SharedPreferences.setMockInitialValues({});
        await UserSession.clearSession();

        final (name, sent) = await _lookup('77166677', (_) async => _name('X'));

        expect(name, isNull);
        expect(sent, isEmpty);
      },
    );
  });

  group('429', () {
    http.Response limited(Object? retryAfter) => _json(429, {
      'status': 'error',
      'message': 'Trop de consultations. Réessayez plus tard.',
      'data': {'retry_after': retryAfter},
    });

    test(
      'met en pause pour la durée annoncée, tous numéros confondus',
      () async {
        var now = DateTime(2026, 12, 15, 10);
        RecipientNameService.clock = () => now;

        final (first, sent1) = await _lookup(
          '77166677',
          (_) async => limited(42),
        );
        expect(first, isNull);
        expect(sent1, hasLength(1));

        now = now.add(const Duration(seconds: 41));
        final (during, sent2) = await _lookup(
          '77166688',
          (_) async => _name('X'),
        );
        expect(during, isNull);
        expect(sent2, isEmpty, reason: 'encore dans les 42 s');

        now = now.add(const Duration(seconds: 2));
        final (after, sent3) = await _lookup(
          '77166688',
          (_) async => _name('Fatouma H.'),
        );
        expect(after, 'Fatouma H.');
        expect(sent3, hasLength(1));
      },
    );

    test('sans retry_after lisible : une minute de pause', () async {
      var now = DateTime(2026, 12, 15, 10);
      RecipientNameService.clock = () => now;

      for (final retryAfter in [null, 'bientôt', 0, -3]) {
        RecipientNameCache.clear();
        now = now.add(const Duration(hours: 1));
        await _lookup('77166677', (_) async => limited(retryAfter));

        now = now.add(const Duration(seconds: 59));
        final (during, sent) = await _lookup(
          '77166688',
          (_) async => _name('X'),
        );
        expect(during, isNull, reason: '$retryAfter');
        expect(sent, isEmpty, reason: '$retryAfter');

        now = now.add(const Duration(seconds: 2));
        final (after, _) = await _lookup('77166688', (_) async => _name('Y'));
        expect(after, 'Y', reason: '$retryAfter');
      }
    });
  });

  group('mémoire', () {
    test('un numéro déjà demandé ne repart pas avant 5 minutes', () async {
      var now = DateTime(2026, 12, 15, 10);
      RecipientNameService.clock = () => now;

      final (first, sent1) = await _lookup(
        '77166677',
        (_) async => _name('Moussa A.'),
      );
      expect(first, 'Moussa A.');
      expect(sent1, hasLength(1));

      now = now.add(const Duration(minutes: 4, seconds: 59));
      final (again, sent2) = await _lookup(
        '77166677',
        (_) async => _name('Autre N.'),
      );
      expect(again, 'Moussa A.');
      expect(sent2, isEmpty);

      now = now.add(const Duration(seconds: 2));
      final (later, sent3) = await _lookup(
        '77166677',
        (_) async => _name('Autre N.'),
      );
      expect(later, 'Autre N.');
      expect(sent3, hasLength(1));
    });

    test('« pas de nom » est retenu aussi', () async {
      await _lookup('77166677', (_) async => _name(null));

      final (name, sent) = await _lookup('77166677', (_) async => _name('X'));
      expect(name, isNull);
      expect(sent, isEmpty);
    });

    test('un échec n\'est pas retenu : l\'essai suivant repart', () async {
      await _lookup('77166677', (_) async => _json(500, {'status': 'error'}));

      final (name, sent) = await _lookup(
        '77166677',
        (_) async => _name('Moussa A.'),
      );
      expect(name, 'Moussa A.');
      expect(sent, hasLength(1));
    });

    test('chaque numéro a sa réponse', () async {
      await _lookup('77166677', (_) async => _name('Moussa A.'));

      final (other, sent) = await _lookup(
        '77166688',
        (_) async => _name('Fatouma H.'),
      );
      expect(other, 'Fatouma H.');
      expect(sent, hasLength(1));
    });

    for (final (label, endSession) in [
      ('fin de session', UserSession.clearSession),
      ('déconnexion explicite', UserSession.clearAllData),
    ]) {
      test('$label : la mémoire et la pause sont vidées', () async {
        var now = DateTime(2026, 12, 15, 10);
        RecipientNameService.clock = () => now;
        await _lookup('77166677', (_) async => _name('Moussa A.'));
        await _lookup(
          '77166688',
          (_) async => _json(429, {
            'data': {'retry_after': 600},
          }),
        );

        await endSession();
        await UserSession.createSession(
          '25377111111',
          sessionToken: 'autre-jeton-123',
        );

        final (name, sent) = await _lookup(
          '77166677',
          (_) async => _name('Nouveau N.'),
        );
        expect(
          name,
          'Nouveau N.',
          reason: 'ni réponse ni pause de l\'ancien compte',
        );
        expect(sent, hasLength(1));
      });
    }
  });

  group('displayName', () {
    Future<String?> display(
      String number,
      Future<http.Response> Function(http.Request request) handler,
    ) => http.runWithClient(
      () => RecipientNameService.displayName(number),
      () => MockClient(handler),
    );

    test('le nom du serveur passe avant celui du répertoire', () async {
      RecentRecipientsService.noteContactName('77166601', 'Contact Local');

      expect(
        await display('77166601', (_) async => _name('Fatouma H.')),
        'Fatouma H.',
      );
    });

    test('sans nom côté serveur, celui du répertoire', () async {
      RecentRecipientsService.noteContactName('77166602', 'Contact Local');

      expect(
        await display('77166602', (_) async => _name(null)),
        'Contact Local',
      );
    });

    test('serveur en panne : celui du répertoire', () async {
      RecentRecipientsService.noteContactName('77166603', 'Contact Local');

      expect(
        await display(
          '77166603',
          (_) async => throw http.ClientException('coupé'),
        ),
        'Contact Local',
      );
    });

    test('aucun nom nulle part : null', () async {
      expect(await display('77166604', (_) async => _name(null)), isNull);
    });

    test(
      'ne lève jamais, même si la liste des récents est illisible',
      () async {
        // Une valeur d'un autre type que du texte fait échouer la lecture.
        SharedPreferences.setMockInitialValues({
          'recent_recipients_77000000': 42,
        });
        await UserSession.clearSession();
        await UserSession.createSession(_phone, sessionToken: _token);

        expect(await display('77166605', (_) async => _name(null)), isNull);
      },
    );
  });
}
