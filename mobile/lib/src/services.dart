import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'models.dart';

abstract interface class ConnectionStore {
  Future<ConnectionConfig?> read();
  Future<void> write(ConnectionConfig config);
  Future<void> clear();
}

abstract interface class ClaudeTimerStore {
  Future<DateTime?> readResetAt();
  Future<void> writeResetAt(DateTime? value);
}

class NoopClaudeTimerStore implements ClaudeTimerStore {
  const NoopClaudeTimerStore();

  @override
  Future<DateTime?> readResetAt() async => null;

  @override
  Future<void> writeResetAt(DateTime? value) async {}
}

class SecureClaudeTimerStore implements ClaudeTimerStore {
  SecureClaudeTimerStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'usage.claudeResetAt';
  final FlutterSecureStorage _storage;

  @override
  Future<DateTime?> readResetAt() async {
    return DateTime.tryParse(await _storage.read(key: _key) ?? '');
  }

  @override
  Future<void> writeResetAt(DateTime? value) async {
    if (value == null) {
      await _storage.delete(key: _key);
    } else {
      await _storage.write(key: _key, value: value.toIso8601String());
    }
  }
}

class SecureConnectionStore implements ConnectionStore {
  SecureConnectionStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _endpointKey = 'connection.endpoint';
  static const _secretKey = 'connection.secret';
  static const _macKey = 'connection.mac';
  static const _broadcastKey = 'connection.broadcast';
  static const _nameKey = 'connection.name';
  static const _remoteEndpointKey = 'connection.remoteEndpoint';
  static const _modeKey = 'connection.mode';
  static const _automaticFallbackMigrationKey =
      'connection.automaticFallbackV1';
  final FlutterSecureStorage _storage;

  @override
  Future<void> clear() async {
    for (final key in [
      _endpointKey,
      _secretKey,
      _macKey,
      _broadcastKey,
      _nameKey,
      _remoteEndpointKey,
      _modeKey,
      _automaticFallbackMigrationKey,
    ]) {
      await _storage.delete(key: key);
    }
  }

  @override
  Future<ConnectionConfig?> read() async {
    final values = await Future.wait([
      _storage.read(key: _endpointKey),
      _storage.read(key: _secretKey),
      _storage.read(key: _macKey),
      _storage.read(key: _broadcastKey),
      _storage.read(key: _nameKey),
      _storage.read(key: _remoteEndpointKey),
      _storage.read(key: _modeKey),
      _storage.read(key: _automaticFallbackMigrationKey),
    ]);
    if (values.take(4).any((value) => value == null || value.isEmpty)) {
      return null;
    }
    var connectionMode = ConnectionMode.values.firstWhere(
      (mode) => mode.name == values[6],
      orElse: () => ConnectionMode.automatic,
    );
    final needsAutomaticFallbackMigration =
        values[7] != '1' &&
        connectionMode == ConnectionMode.tailscale &&
        values[5] != null &&
        values[5]!.isNotEmpty;
    if (needsAutomaticFallbackMigration) {
      connectionMode = ConnectionMode.automatic;
      await Future.wait([
        _storage.write(key: _modeKey, value: connectionMode.name),
        _storage.write(key: _automaticFallbackMigrationKey, value: '1'),
      ]);
    }
    return ConnectionConfig(
      endpoint: values[0]!,
      deviceSecretBase64: values[1]!,
      macAddress: values[2]!,
      broadcastAddress: values[3]!,
      machineName: values[4] ?? 'MacBook',
      remoteEndpoint: values[5],
      connectionMode: connectionMode,
    );
  }

  @override
  Future<void> write(ConnectionConfig config) async {
    await _storage.write(key: _endpointKey, value: config.endpoint);
    await _storage.write(key: _secretKey, value: config.deviceSecretBase64);
    await _storage.write(key: _macKey, value: config.macAddress);
    await _storage.write(key: _broadcastKey, value: config.broadcastAddress);
    await _storage.write(key: _nameKey, value: config.machineName);
    await _storage.write(key: _modeKey, value: config.connectionMode.name);
    await _storage.write(key: _automaticFallbackMigrationKey, value: '1');
    if (config.remoteEndpoint == null) {
      await _storage.delete(key: _remoteEndpointKey);
    } else {
      await _storage.write(
        key: _remoteEndpointKey,
        value: config.remoteEndpoint,
      );
    }
  }
}

abstract interface class RemoteGateway {
  Future<ConnectionConfig> pair({
    required String endpoint,
    required String code,
    required String deviceName,
  });

  Future<void> runAction(ConnectionConfig config, RemoteAction action);
  Future<UsageOverview> fetchUsage(ConnectionConfig config);

  /// Sends a message to the given tool's ongoing conversation on the Mac and
  /// waits for its reply. Pass [reset] to start a fresh conversation instead,
  /// or [resumeSessionId] to switch to a session picked from
  /// [fetchChatSessions] (an empty [message] then just switches the active
  /// session without spending a turn).
  Future<ChatReply> sendChatMessage(
    ConnectionConfig config,
    ChatTool tool,
    String message, {
    bool reset = false,
    String? resumeSessionId,
  });

  /// Lists recent Claude/Codex conversations for the current workspace,
  /// including ones started outside the app (e.g. from an IDE).
  Future<List<ChatSessionSummary>> fetchChatSessions(
    ConnectionConfig config,
    ChatTool tool,
  );

  Future<String> getWorkspace(ConnectionConfig config);
  Future<String> setWorkspace(ConnectionConfig config, String path);

  /// Lists the subfolders of [path] (or the current workspace when omitted)
  /// so the phone can pick a project folder without a Mac-side file dialog.
  Future<DirectoryListing> browse(ConnectionConfig config, {String? path});
}

class HttpRemoteGateway implements RemoteGateway {
  HttpRemoteGateway({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<UsageOverview> fetchUsage(ConnectionConfig config) async {
    const path = '/v1/usage';
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final headers = await RequestSigner.createHeaders(
          secret: base64Decode(config.deviceSecretBase64),
          method: 'GET',
          path: path,
          body: '',
        );
        final response = await _client
            .get(Uri.parse('$endpoint$path'), headers: headers)
            .timeout(const Duration(seconds: 8));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Kontingent konnte nicht geladen werden.',
          );
        }
        return UsageOverview.fromJson(payload);
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<ConnectionConfig> pair({
    required String endpoint,
    required String code,
    required String deviceName,
  }) async {
    final session = await PairingClientSession.create();
    final response = await _client
        .post(
          Uri.parse('$endpoint/v1/pair'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'code': code,
            'deviceName': deviceName,
            'clientPublicKey': base64Encode(session.publicKeyBytes),
          }),
        )
        .timeout(const Duration(seconds: 8));
    final payload = _decodeResponse(response);
    if (response.statusCode != 200) {
      throw RemoteException(
        payload['error'] as String? ?? 'Kopplung fehlgeschlagen.',
      );
    }
    final envelopeJson = payload['envelope'];
    if (envelopeJson is! Map<String, dynamic>) {
      throw const FormatException('Ungültige Antwort vom Mac.');
    }
    final secret = await session.decrypt(
      PairingEnvelope.fromJson(envelopeJson.cast<String, Object?>()),
    );
    return ConnectionConfig(
      endpoint: endpoint,
      deviceSecretBase64: base64Encode(secret),
      macAddress: _requiredString(payload, 'macAddress'),
      broadcastAddress: _requiredString(payload, 'broadcastAddress'),
      machineName: _requiredString(payload, 'machineName'),
    );
  }

  @override
  Future<void> runAction(ConnectionConfig config, RemoteAction action) async {
    if (action == RemoteAction.wake || action == RemoteAction.all) {
      await _sendWakeOnLan(config);
    }
    final path = '/v1/actions/${action.name}';
    const body = '{}';
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    final attempts = action == RemoteAction.wake || action == RemoteAction.all
        ? 3
        : 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
      for (final endpoint in _endpoints(config)) {
        try {
          final signatureHeaders = await RequestSigner.createHeaders(
            secret: secret,
            method: 'POST',
            path: path,
            body: body,
          );
          final response = await _client
              .post(
                Uri.parse('$endpoint$path'),
                headers: {
                  'content-type': 'application/json',
                  ...signatureHeaders,
                },
                body: body,
              )
              .timeout(const Duration(seconds: 5));
          final payload = _decodeResponse(response);
          if (response.statusCode != 200) {
            throw RemoteException(
              payload['error'] as String? ?? 'Aktion fehlgeschlagen.',
            );
          }
          return;
        } catch (error) {
          lastError = error;
        }
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<ChatReply> sendChatMessage(
    ConnectionConfig config,
    ChatTool tool,
    String message, {
    bool reset = false,
    String? resumeSessionId,
  }) async {
    final path = '/v1/chat/${tool.name}';
    final body = jsonEncode({
      'message': message,
      'reset': reset,
      'resumeSessionId': ?resumeSessionId,
    });
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final signatureHeaders = await RequestSigner.createHeaders(
          secret: secret,
          method: 'POST',
          path: path,
          body: body,
        );
        final response = await _client
            .post(
              Uri.parse('$endpoint$path'),
              headers: {
                'content-type': 'application/json',
                ...signatureHeaders,
              },
              body: body,
            )
            .timeout(const Duration(seconds: 130));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Nachricht konnte nicht gesendet werden.',
          );
        }
        return ChatReply(
          text: payload['reply'] as String? ?? '',
          isError: payload['isError'] == true,
        );
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<List<ChatSessionSummary>> fetchChatSessions(
    ConnectionConfig config,
    ChatTool tool,
  ) async {
    final path = '/v1/chat/${tool.name}/sessions';
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final headers = await RequestSigner.createHeaders(
          secret: secret,
          method: 'GET',
          path: path,
          body: '',
        );
        final response = await _client
            .get(Uri.parse('$endpoint$path'), headers: headers)
            .timeout(const Duration(seconds: 8));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Verlauf konnte nicht geladen werden.',
          );
        }
        return (payload['sessions'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (value) =>
                  ChatSessionSummary.fromJson(value.cast<String, dynamic>()),
            )
            .toList();
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<String> getWorkspace(ConnectionConfig config) async {
    const path = '/v1/workspace';
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final headers = await RequestSigner.createHeaders(
          secret: secret,
          method: 'GET',
          path: path,
          body: '',
        );
        final response = await _client
            .get(Uri.parse('$endpoint$path'), headers: headers)
            .timeout(const Duration(seconds: 8));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Ordner konnte nicht geladen werden.',
          );
        }
        return _requiredString(payload, 'path');
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<String> setWorkspace(ConnectionConfig config, String path) async {
    const endpointPath = '/v1/workspace';
    final body = jsonEncode({'path': path});
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final headers = await RequestSigner.createHeaders(
          secret: secret,
          method: 'POST',
          path: endpointPath,
          body: body,
        );
        final response = await _client
            .post(
              Uri.parse('$endpoint$endpointPath'),
              headers: {'content-type': 'application/json', ...headers},
              body: body,
            )
            .timeout(const Duration(seconds: 8));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Ordner konnte nicht gesetzt werden.',
          );
        }
        return _requiredString(payload, 'path');
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  @override
  Future<DirectoryListing> browse(
    ConnectionConfig config, {
    String? path,
  }) async {
    const endpointPath = '/v1/browse';
    final body = jsonEncode({'path': ?path});
    final secret = base64Decode(config.deviceSecretBase64);
    Object? lastError;
    for (final endpoint in _endpoints(config)) {
      try {
        final headers = await RequestSigner.createHeaders(
          secret: secret,
          method: 'POST',
          path: endpointPath,
          body: body,
        );
        final response = await _client
            .post(
              Uri.parse('$endpoint$endpointPath'),
              headers: {'content-type': 'application/json', ...headers},
              body: body,
            )
            .timeout(const Duration(seconds: 8));
        final payload = _decodeResponse(response);
        if (response.statusCode != 200) {
          throw RemoteException(
            payload['error'] as String? ??
                'Ordner konnte nicht geladen werden.',
          );
        }
        return DirectoryListing.fromJson(payload);
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is RemoteException) throw lastError;
    throw const RemoteException(
      'Der Mac ist nicht erreichbar. Prüfe Tailscale oder das lokale WLAN.',
    );
  }

  static Iterable<String> _endpoints(ConnectionConfig config) sync* {
    final remote = config.remoteEndpoint;
    switch (config.connectionMode) {
      case ConnectionMode.automatic:
        if (remote != null && remote.isNotEmpty && remote != config.endpoint) {
          yield remote;
        }
        yield config.endpoint;
      case ConnectionMode.tailscale:
        if (remote != null && remote.isNotEmpty) {
          yield remote;
        }
      case ConnectionMode.local:
        yield config.endpoint;
    }
  }

  static Map<String, dynamic> _decodeResponse(http.Response response) {
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Ungültige Antwort vom Mac.');
    }
    return decoded;
  }

  static String _requiredString(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String || value.isEmpty) {
      throw const FormatException('Ungültige Antwort vom Mac.');
    }
    return value;
  }

  static Future<void> _sendWakeOnLan(ConnectionConfig config) async {
    try {
      final macBytes = config.macAddress
          .split(':')
          .map((part) => int.parse(part, radix: 16))
          .toList();
      if (macBytes.length != 6) return;
      final packet = <int>[
        ...List<int>.filled(6, 0xff),
        for (var index = 0; index < 16; index++) ...macBytes,
      ];
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      try {
        socket.broadcastEnabled = true;
        socket.send(packet, InternetAddress(config.broadcastAddress), 9);
      } finally {
        socket.close();
      }
    } catch (_) {
      // The authenticated HTTP wake request still gets a chance to succeed.
    }
  }
}

class RemoteException implements Exception {
  const RemoteException(this.message);

  final String message;

  @override
  String toString() => message;
}
