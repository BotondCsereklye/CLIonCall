import 'dart:convert';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('pairing encryption', () {
    test('only the client key can decrypt the paired device secret', () async {
      final client = await PairingClientSession.create();
      final otherClient = await PairingClientSession.create();
      final secret = List<int>.generate(32, (index) => index);

      final envelope = await createPairingEnvelope(
        clientPublicKey: client.publicKeyBytes,
        deviceSecret: secret,
      );

      expect(await client.decrypt(envelope), secret);
      await expectLater(otherClient.decrypt(envelope), throwsA(isA<Object>()));
    });

    test('pairing envelopes survive JSON transport', () async {
      final client = await PairingClientSession.create();
      final envelope = await createPairingEnvelope(
        clientPublicKey: client.publicKeyBytes,
        deviceSecret: List<int>.filled(32, 7),
      );

      final decoded = PairingEnvelope.fromJson(
        jsonDecode(jsonEncode(envelope.toJson())) as Map<String, Object?>,
      );

      expect(await client.decrypt(decoded), List<int>.filled(32, 7));
    });
  });

  group('request signing', () {
    final secret = List<int>.generate(32, (index) => 255 - index);
    final timestamp = DateTime.utc(2026, 7, 25, 12);

    test('accepts an intact signed request', () async {
      final headers = await RequestSigner.createHeaders(
        secret: secret,
        method: 'POST',
        path: '/v1/actions/all',
        body: '{}',
        now: timestamp,
        nonce: 'fixed-test-nonce',
      );

      expect(
        await RequestSigner.verify(
          secret: secret,
          method: 'POST',
          path: '/v1/actions/all',
          body: '{}',
          headers: headers,
          now: timestamp.add(const Duration(seconds: 10)),
        ),
        isTrue,
      );
    });

    test('rejects body tampering and expired timestamps', () async {
      final headers = await RequestSigner.createHeaders(
        secret: secret,
        method: 'POST',
        path: '/v1/actions/codex',
        body: '{}',
        now: timestamp,
        nonce: 'fixed-test-nonce',
      );

      expect(
        await RequestSigner.verify(
          secret: secret,
          method: 'POST',
          path: '/v1/actions/codex',
          body: '{"changed":true}',
          headers: headers,
          now: timestamp,
        ),
        isFalse,
      );
      expect(
        await RequestSigner.verify(
          secret: secret,
          method: 'POST',
          path: '/v1/actions/codex',
          body: '{}',
          headers: headers,
          now: timestamp.add(const Duration(minutes: 3)),
        ),
        isFalse,
      );
    });
  });
}
