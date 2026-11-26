import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:dtservices/services/crash_reporting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Report = ({
  Object error,
  StackTrace? stack,
  bool fatal,
  String? reason,
});

/// Destination factice : garde ce qui serait parti chez Crashlytics.
class _FakeSink implements CrashSink {
  bool? collection;
  final List<_Report> reports = [];
  Object? failOnSetCollection;
  Object? failOnRecord;
  bool asyncFailure = false;

  @override
  Future<void> setCollectionEnabled(bool enabled) async {
    if (failOnSetCollection != null) throw failOnSetCollection!;
    collection = enabled;
  }

  @override
  Future<void> record(
    Object error,
    StackTrace? stack, {
    required bool fatal,
    String? reason,
  }) {
    if (failOnRecord != null && !asyncFailure) throw failOnRecord!;
    if (failOnRecord != null) return Future.error(failOnRecord!);
    reports.add((error: error, stack: stack, fatal: fatal, reason: reason));
    return Future.value();
  }
}

void main() {
  late _FakeSink sink;
  late FlutterExceptionHandler? savedFlutterHandler;
  late ErrorCallback? savedPlatformHandler;

  setUp(() {
    sink = _FakeSink();
    CrashReporting.sinkForTest = sink;
    savedFlutterHandler = FlutterError.onError;
    savedPlatformHandler = PlatformDispatcher.instance.onError;
  });

  tearDown(() {
    FlutterError.onError = savedFlutterHandler;
    PlatformDispatcher.instance.onError = savedPlatformHandler;
  });

  // Ce qui part chez un tiers ne doit contenir ni numéro, ni code, ni jeton.
  group('scrub', () {
    String scrub(String s) => CrashReporting.scrub(s);

    test('un numéro dans une adresse appelée', () {
      final out = scrub(
        'ClientException: Connection closed, '
        'uri=https://mydtapp.djiboutitelecom.dj/api/air/balance/25377123456',
      );

      expect(out, isNot(contains('25377123456')));
      expect(out, contains('/api/air/balance/***'));
    });

    test('un numéro local à 8 chiffres et un code à 6 chiffres', () {
      final out = scrub('Échec pour 77123456, code 482913');

      expect(out, isNot(contains('77123456')));
      expect(out, isNot(contains('482913')));
    });

    test('jeton Bearer', () {
      final out = scrub('Authorization: Bearer abc.def-ghi_123');

      expect(out, isNot(contains('abc.def-ghi_123')));
      expect(out, contains('Bearer ***'));
    });

    test('adresse e-mail', () {
      expect(scrub('contact kassim@example.dj refusé'), isNot(contains('@')));
    });

    test('identifiant long (jeton de session, jeton FCM)', () {
      const token = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9';

      expect(scrub('session $token expirée'), isNot(contains(token)));
    });

    test('valeurs de champs sensibles, même courtes', () {
      final out = scrub(
        '{"pincode":"1234","new_pin":"5678","otp":"99","phone":"x"} '
        "pin='4321' voucher_code=ABCD session_token: tk",
      );

      for (final secret in ['1234', '5678', '4321', 'ABCD', ': tk']) {
        expect(out, isNot(contains(secret)), reason: secret);
      }
      // Les clés restent : elles disent d'où vient l'erreur.
      expect(out, contains('"pincode"'));
      expect(out, contains('new_pin'));
    });

    test('un message sans donnée reste lisible', () {
      for (final message in [
        "type 'Null' is not a subtype of type 'int' in type cast",
        'Bad state: No element',
        'RangeError (index): Invalid value: Not in inclusive range 0..2: 5',
      ]) {
        expect(scrub(message), message);
      }
    });

    test('un message trop long est tronqué', () {
      final out = scrub('mot ' * 500);

      expect(out.length, lessThanOrEqualTo(CrashReporting.maxMessageLength + 1));
      expect(out, endsWith('…'));
    });
  });

  group('recordError', () {
    test('envoie une erreur nettoyée, avec sa pile et son indicateur', () {
      final stack = StackTrace.current;

      CrashReporting.recordError(
        const FormatException('réponse 25377123456 invalide'),
        stack,
        fatal: true,
        reason: 'uncaught',
      );

      expect(sink.reports, hasLength(1));
      final report = sink.reports.single;
      expect(report.error, isA<SanitizedError>());
      final sent = report.error as SanitizedError;
      expect(sent.type, 'FormatException');
      expect(sent.toString(), isNot(contains('25377123456')));
      expect(report.stack, stack);
      expect(report.fatal, isTrue);
      expect(report.reason, 'uncaught');
    });

    test('jamais l\'erreur d\'origine', () {
      CrashReporting.recordError(StateError('x'), null, fatal: false);

      expect(sink.reports.single.error, isNot(isA<StateError>()));
      expect(sink.reports.single.fatal, isFalse);
    });

    test('l\'envoi qui échoue ne fait rien planter', () async {
      sink.failOnRecord = StateError('hors ligne');
      CrashReporting.recordError(Exception('a'), null, fatal: true);

      sink
        ..asyncFailure = true
        ..failOnRecord = StateError('hors ligne');
      CrashReporting.recordError(Exception('b'), null, fatal: true);
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('init', () {
    test('collecte coupée : rien n\'est installé', () async {
      final flutterBefore = FlutterError.onError;
      final platformBefore = PlatformDispatcher.instance.onError;

      await CrashReporting.init(enabled: false);

      expect(sink.collection, isFalse);
      expect(FlutterError.onError, same(flutterBefore));
      expect(PlatformDispatcher.instance.onError, same(platformBefore));
    });

    test('collecte active : les erreurs du framework partent, fatales', () async {
      final seenByPrevious = <FlutterErrorDetails>[];
      FlutterError.onError = seenByPrevious.add;

      await CrashReporting.init(enabled: true);
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: Exception('rendu 77123456'),
          library: 'widgets library',
        ),
      );

      expect(sink.collection, isTrue);
      expect(seenByPrevious, hasLength(1), reason: 'la console garde sa copie');
      final report = sink.reports.single;
      expect(report.fatal, isTrue);
      expect(report.reason, 'flutter/widgets library');
      expect(report.error.toString(), isNot(contains('77123456')));
    });

    test('collecte active : les erreurs asynchrones non rattrapées partent',
        () async {
      await CrashReporting.init(enabled: true);

      final handled = PlatformDispatcher.instance.onError!(
        StateError('boum'),
        StackTrace.current,
      );

      expect(handled, isTrue);
      expect(sink.reports.single.reason, 'uncaught');
      expect(sink.reports.single.fatal, isTrue);
    });

    test('Crashlytics indisponible : pas d\'exception, rien d\'installé',
        () async {
      sink.failOnSetCollection = StateError('Firebase non initialisé');
      final flutterBefore = FlutterError.onError;
      final platformBefore = PlatformDispatcher.instance.onError;

      await CrashReporting.init(enabled: true);

      expect(FlutterError.onError, same(flutterBefore));
      expect(PlatformDispatcher.instance.onError, same(platformBefore));
    });
  });
}
