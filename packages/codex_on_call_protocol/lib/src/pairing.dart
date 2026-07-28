import 'dart:convert';

import 'package:cryptography/cryptography.dart';

final _keyExchange = X25519();
final _cipher = AesGcm.with256bits();

class PairingEnvelope {
  const PairingEnvelope({
    required this.serverPublicKey,
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  factory PairingEnvelope.fromJson(Map<String, Object?> json) {
    return PairingEnvelope(
      serverPublicKey: _decode(json, 'serverPublicKey'),
      nonce: _decode(json, 'nonce'),
      cipherText: _decode(json, 'cipherText'),
      mac: _decode(json, 'mac'),
    );
  }

  final List<int> serverPublicKey;
  final List<int> nonce;
  final List<int> cipherText;
  final List<int> mac;

  Map<String, String> toJson() => {
    'serverPublicKey': base64Encode(serverPublicKey),
    'nonce': base64Encode(nonce),
    'cipherText': base64Encode(cipherText),
    'mac': base64Encode(mac),
  };

  static List<int> _decode(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! String) {
      throw const FormatException('Ungültige Pairing-Antwort.');
    }
    return base64Decode(value);
  }
}

class PairingClientSession {
  PairingClientSession._(this._keyPair, this.publicKeyBytes);

  final SimpleKeyPair _keyPair;
  final List<int> publicKeyBytes;

  static Future<PairingClientSession> create() async {
    final keyPair = await _keyExchange.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    return PairingClientSession._(keyPair, publicKey.bytes);
  }

  Future<List<int>> decrypt(PairingEnvelope envelope) async {
    final sharedKey = await _keyExchange.sharedSecretKey(
      keyPair: _keyPair,
      remotePublicKey: SimplePublicKey(
        envelope.serverPublicKey,
        type: KeyPairType.x25519,
      ),
    );
    return _cipher.decrypt(
      SecretBox(
        envelope.cipherText,
        nonce: envelope.nonce,
        mac: Mac(envelope.mac),
      ),
      secretKey: sharedKey,
    );
  }
}

Future<PairingEnvelope> createPairingEnvelope({
  required List<int> clientPublicKey,
  required List<int> deviceSecret,
}) async {
  if (clientPublicKey.length != 32 || deviceSecret.length != 32) {
    throw const FormatException('Ungültige Schlüssellänge.');
  }
  final serverKeyPair = await _keyExchange.newKeyPair();
  final serverPublicKey = await serverKeyPair.extractPublicKey();
  final sharedKey = await _keyExchange.sharedSecretKey(
    keyPair: serverKeyPair,
    remotePublicKey: SimplePublicKey(clientPublicKey, type: KeyPairType.x25519),
  );
  final secretBox = await _cipher.encrypt(deviceSecret, secretKey: sharedKey);
  return PairingEnvelope(
    serverPublicKey: serverPublicKey.bytes,
    nonce: secretBox.nonce,
    cipherText: secretBox.cipherText,
    mac: secretBox.mac.bytes,
  );
}
