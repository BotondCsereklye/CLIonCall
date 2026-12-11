import 'dart:convert';

import 'package:codex_on_call/src/models.dart';
import 'package:codex_on_call/src/services.dart';
import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('secure store writes, reads, and clears the pairing', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SecureConnectionStore();
    const config = ConnectionConfig(
      endpoint: 'http://192.168.1.210:41234',
      remoteEndpoint: 'https://test-mac.example.ts.net',
      connectionMode: ConnectionMode.tailscale,
      deviceSecretBase64: 'c2VjcmV0',
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
      machineName: 'Test Mac',
    );

    expect(await store.read(), isNull);
    await store.write(config);
    final restored = await store.read();
    expect(restored?.endpoint, config.endpoint);
    expect(restored?.remoteEndpoint, config.remoteEndpoint);
    expect(restored?.connectionMode, ConnectionMode.tailscale);
    expect(restored?.machineName, config.machineName);
    await store.clear();
    expect(await store.read(), isNull);
  });

  test(
    'migrates the affected Tailscale-only setup to automatic fallback once',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'connection.endpoint': 'http://192.168.1.210:41234',
        'connection.secret': 'c2VjcmV0',
        'connection.mac': 'aa:bb:cc:dd:ee:ff',
        'connection.broadcast': '192.168.1.255',
        'connection.name': 'Test Mac',
        'connection.remoteEndpoint': 'https://test-mac.example.ts.net',
        'connection.mode': 'tailscale',
      });
      final store = SecureConnectionStore();

      final migrated = await store.read();

      expect(migrated?.connectionMode, ConnectionMode.automatic);

      await store.write(migrated!.withConnectionMode(ConnectionMode.tailscale));
      expect((await store.read())?.connectionMode, ConnectionMode.tailscale);
    },
  );

  test('HTTP gateway decrypts the pairing secret', () async {
    final secret = List<int>.filled(32, 17);
    final gateway = HttpRemoteGateway(
      client: MockClient((request) async {
        expect(request.url.path, '/v1/pair');
        final requestJson = jsonDecode(request.body) as Map<String, dynamic>;
        expect(requestJson['code'], '482913');
        final envelope = await createPairingEnvelope(
          clientPublicKey: base64Decode(
            requestJson['clientPublicKey'] as String,
          ),
          deviceSecret: secret,
        );
        return http.Response(
          jsonEncode({
            'envelope': envelope.toJson(),
            'macAddress': 'aa:bb:cc:dd:ee:ff',
            'broadcastAddress': '192.168.1.255',
            'machineName': 'Test Mac',
          }),
          200,
        );
      }),
    );

    final config = await gateway.pair(
      endpoint: 'http://192.168.1.210:41234',
      code: '482913',
      deviceName: 'Test Phone',
    );

    expect(base64Decode(config.deviceSecretBase64), secret);
    expect(config.machineName, 'Test Mac');
  });

  test('HTTP gateway signs an action without sending the secret', () async {
    final secret = List<int>.generate(32, (index) => index);
    final gateway = HttpRemoteGateway(
      client: MockClient((request) async {
        expect(request.url.path, '/v1/actions/codex');
        expect(request.headers.values, isNot(contains(base64Encode(secret))));
        expect(
          await RequestSigner.verify(
            secret: secret,
            method: request.method,
            path: request.url.path,
            body: request.body,
            headers: request.headers,
          ),
          isTrue,
        );
        return http.Response('{"ok":true}', 200);
      }),
    );
    final config = ConnectionConfig(
      endpoint: 'http://192.168.1.210:41234',
      deviceSecretBase64: base64Encode(secret),
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
    );

    await gateway.runAction(config, RemoteAction.codex);
  });

  test(
    'HTTP gateway falls back from remote HTTPS to the local endpoint',
    () async {
      final requestedHosts = <String>[];
      final secret = List<int>.generate(32, (index) => index);
      final gateway = HttpRemoteGateway(
        client: MockClient((request) async {
          requestedHosts.add(request.url.host);
          if (request.url.host == 'test-mac.example.ts.net') {
            throw http.ClientException('Tailscale ist nicht aktiv.');
          }
          expect(
            await RequestSigner.verify(
              secret: secret,
              method: request.method,
              path: request.url.path,
              body: request.body,
              headers: request.headers,
            ),
            isTrue,
          );
          return http.Response('{"ok":true}', 200);
        }),
      );
      final config = ConnectionConfig(
        endpoint: 'http://192.168.1.210:41234',
        remoteEndpoint: 'https://test-mac.example.ts.net',
        deviceSecretBase64: base64Encode(secret),
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '192.168.1.255',
      );

      await gateway.runAction(config, RemoteAction.codex);

      expect(requestedHosts, ['test-mac.example.ts.net', '192.168.1.210']);
    },
  );

  test('Tailscale mode never falls back to the local endpoint', () async {
    final requestedHosts = <String>[];
    final secret = List<int>.generate(32, (index) => index);
    final gateway = HttpRemoteGateway(
      client: MockClient((request) async {
        requestedHosts.add(request.url.host);
        return http.Response('{"ok":true}', 200);
      }),
    );
    final config = ConnectionConfig(
      endpoint: 'http://192.168.1.210:41234',
      remoteEndpoint: 'https://test-mac.example.ts.net',
      connectionMode: ConnectionMode.tailscale,
      deviceSecretBase64: base64Encode(secret),
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
    );

    await gateway.runAction(config, RemoteAction.codex);

    expect(requestedHosts, ['test-mac.example.ts.net']);
  });

  test('local mode ignores the saved Tailscale endpoint', () async {
    final requestedHosts = <String>[];
    final secret = List<int>.generate(32, (index) => index);
    final gateway = HttpRemoteGateway(
      client: MockClient((request) async {
        requestedHosts.add(request.url.host);
        return http.Response('{"ok":true}', 200);
      }),
    );
    final config = ConnectionConfig(
      endpoint: 'http://192.168.1.210:41234',
      remoteEndpoint: 'https://test-mac.example.ts.net',
      connectionMode: ConnectionMode.local,
      deviceSecretBase64: base64Encode(secret),
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
    );

    await gateway.runAction(config, RemoteAction.codex);

    expect(requestedHosts, ['192.168.1.210']);
  });

  test('HTTP gateway surfaces the Mac error message', () async {
    final gateway = HttpRemoteGateway(
      client: MockClient(
        (_) async => http.Response('{"error":"Nicht autorisiert."}', 401),
      ),
    );
    final config = ConnectionConfig(
      endpoint: 'http://192.168.1.210:41234',
      deviceSecretBase64: base64Encode(List<int>.filled(32, 1)),
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
    );

    await expectLater(
      gateway.runAction(config, RemoteAction.claude),
      throwsA(
        isA<RemoteException>().having(
          (error) => error.message,
          'message',
          'Nicht autorisiert.',
        ),
      ),
    );
  });

  test('HTTP gateway reads signed usage data', () async {
    final secret = List<int>.filled(32, 8);
    final gateway = HttpRemoteGateway(
      client: MockClient((request) async {
        expect(request.url.path, '/v1/usage');
        expect(
          await RequestSigner.verify(
            secret: secret,
            method: 'GET',
            path: '/v1/usage',
            body: '',
            headers: request.headers,
          ),
          isTrue,
        );
        return http.Response('''
{"checkedAt":"2026-07-25T12:00:00Z","providers":[{"id":"codex","status":"available","remainingPercent":17,"exhausted":false,"windows":[{"kind":"weekly","remainingPercent":17,"usedPercent":83,"resetsAt":"2026-07-28T17:22:16Z"}]},{"id":"claude","status":"unavailable","windows":[]}]}
''', 200);
      }),
    );

    final usage = await gateway.fetchUsage(
      ConnectionConfig(
        endpoint: 'http://192.168.1.210:41234',
        deviceSecretBase64: base64Encode(secret),
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '192.168.1.255',
      ),
    );

    expect(usage.provider('codex')?.remainingPercent, 17);
    expect(usage.provider('claude')?.status, UsageAvailability.unavailable);
  });

  test(
    'usage falls back to the local endpoint when remote is offline',
    () async {
      final requestedHosts = <String>[];
      final secret = List<int>.filled(32, 8);
      final gateway = HttpRemoteGateway(
        client: MockClient((request) async {
          requestedHosts.add(request.url.host);
          if (request.url.host == 'test-mac.example.ts.net') {
            throw http.ClientException('Tailscale ist nicht aktiv.');
          }
          return http.Response(
            '{"checkedAt":"2026-07-25T12:00:00Z","providers":[]}',
            200,
          );
        }),
      );

      await gateway.fetchUsage(
        ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          remoteEndpoint: 'https://test-mac.example.ts.net',
          deviceSecretBase64: base64Encode(secret),
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      );

      expect(requestedHosts, ['test-mac.example.ts.net', '192.168.1.210']);
    },
  );

  test(
    'HTTP gateway sends a signed chat message and reads the reply',
    () async {
      final secret = List<int>.filled(32, 8);
      final gateway = HttpRemoteGateway(
        client: MockClient((request) async {
          expect(request.url.path, '/v1/chat/claude');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['message'], 'Hallo!');
          expect(body['reset'], isFalse);
          expect(
            await RequestSigner.verify(
              secret: secret,
              method: 'POST',
              path: '/v1/chat/claude',
              body: request.body,
              headers: request.headers,
            ),
            isTrue,
          );
          return http.Response(
            jsonEncode({'reply': 'Hi zurück', 'isError': false}),
            200,
          );
        }),
      );

      final reply = await gateway.sendChatMessage(
        ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: base64Encode(secret),
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        ChatTool.claude,
        'Hallo!',
      );

      expect(reply.text, 'Hi zurück');
      expect(reply.isError, isFalse);
    },
  );

  test('HTTP gateway surfaces a chat failure from the Mac', () async {
    final gateway = HttpRemoteGateway(
      client: MockClient(
        (_) async =>
            http.Response('{"error":"Codex ist nicht angemeldet."}', 502),
      ),
    );

    await expectLater(
      gateway.sendChatMessage(
        ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: base64Encode(List<int>.filled(32, 1)),
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        ChatTool.codex,
        'Hi',
      ),
      throwsA(
        isA<RemoteException>().having(
          (error) => error.message,
          'message',
          'Codex ist nicht angemeldet.',
        ),
      ),
    );
  });

  test('usage selects the most constrained quota window', () {
    final provider = UsageProvider.fromJson({
      'id': 'codex',
      'status': 'available',
      'windows': [
        {
          'kind': 'short',
          'remainingPercent': 72,
          'resetsAt': '2026-07-25T18:00:00Z',
        },
        {
          'kind': 'weekly',
          'remainingPercent': 12,
          'resetsAt': '2026-07-31T18:00:00Z',
        },
      ],
    });

    expect(provider.remainingPercent, 12);
    expect(provider.windows, hasLength(2));
    expect(provider.windows.first.kind, UsageWindowKind.short);
    expect(provider.windows.last.kind, UsageWindowKind.weekly);
    expect(provider.windows.last.usedPercent, 88);
  });
}
