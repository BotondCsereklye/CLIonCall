import 'dart:math';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';

import 'models.dart';
import 'store.dart';

typedef Clock = DateTime Function();
typedef SecretFactory = List<int> Function();

class PairingException implements Exception {
  const PairingException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PairingResult {
  const PairingResult({required this.envelope, required this.device});

  final PairingEnvelope envelope;
  final PairedDevice device;
}

class PairingManager {
  PairingManager({
    required this.store,
    required this.pairingCode,
    required this.pairingExpiresAt,
    Clock? now,
    SecretFactory? secretFactory,
  }) : _now = now ?? DateTime.now,
       _secretFactory = secretFactory ?? _randomSecret;

  final DeviceStore store;
  final String? pairingCode;
  final DateTime? pairingExpiresAt;
  final Clock _now;
  final SecretFactory _secretFactory;
  bool _used = false;
  int _attempts = 0;

  Future<bool> get isPaired async => await store.read() != null;

  Future<PairingResult> pair({
    required String code,
    required String deviceName,
    required List<int> clientPublicKey,
  }) async {
    final expectedCode = pairingCode;
    final expiresAt = pairingExpiresAt;
    if (_used ||
        _attempts >= 10 ||
        expectedCode == null ||
        expiresAt == null ||
        _now().isAfter(expiresAt)) {
      throw const PairingException(
        'Der Kopplungscode ist falsch oder abgelaufen.',
      );
    }
    _attempts++;
    if (!_constantTimeEquals(code, expectedCode)) {
      throw const PairingException(
        'Der Kopplungscode ist falsch oder abgelaufen.',
      );
    }
    final cleanName = deviceName.trim();
    if (cleanName.isEmpty || cleanName.length > 80) {
      throw const PairingException('Ungültiger Gerätename.');
    }
    if (clientPublicKey.length != 32) {
      throw const PairingException('Ungültiger Geräteschlüssel.');
    }
    final secret = _secretFactory();
    if (secret.length != 32) {
      throw StateError('SecretFactory muss 32 Bytes liefern.');
    }
    _used = true;
    final envelope = await createPairingEnvelope(
      clientPublicKey: clientPublicKey,
      deviceSecret: secret,
    );
    final device = PairedDevice(deviceName: cleanName, secret: secret);
    await store.write(device);
    return PairingResult(envelope: envelope, device: device);
  }

  static List<int> _randomSecret() {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256));
  }

  static bool _constantTimeEquals(String left, String right) {
    if (left.length != right.length) return false;
    var result = 0;
    for (var index = 0; index < left.length; index++) {
      result |= left.codeUnitAt(index) ^ right.codeUnitAt(index);
    }
    return result == 0;
  }
}
