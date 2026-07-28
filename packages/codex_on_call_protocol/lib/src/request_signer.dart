import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

class RequestSigner {
  static const timestampHeader = 'x-codex-on-call-timestamp';
  static const nonceHeader = 'x-codex-on-call-nonce';
  static const signatureHeader = 'x-codex-on-call-signature';
  static const allowedClockSkew = Duration(seconds: 90);

  static Future<Map<String, String>> createHeaders({
    required List<int> secret,
    required String method,
    required String path,
    required String body,
    DateTime? now,
    String? nonce,
  }) async {
    final timestamp =
        (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/
        Duration.millisecondsPerSecond;
    final requestNonce = nonce ?? _newNonce();
    return {
      timestampHeader: '$timestamp',
      nonceHeader: requestNonce,
      signatureHeader: await _signature(
        secret: secret,
        method: method,
        path: path,
        body: body,
        timestamp: timestamp,
        nonce: requestNonce,
      ),
    };
  }

  static Future<bool> verify({
    required List<int> secret,
    required String method,
    required String path,
    required String body,
    required Map<String, String> headers,
    DateTime? now,
  }) async {
    final timestamp = int.tryParse(headers[timestampHeader] ?? '');
    final nonce = headers[nonceHeader];
    final suppliedSignature = headers[signatureHeader];
    if (timestamp == null ||
        nonce == null ||
        nonce.length < 8 ||
        suppliedSignature == null) {
      return false;
    }
    final requestTime = DateTime.fromMillisecondsSinceEpoch(
      timestamp * Duration.millisecondsPerSecond,
      isUtc: true,
    );
    final difference = (now ?? DateTime.now().toUtc()).difference(requestTime);
    if (difference.abs() > allowedClockSkew) {
      return false;
    }
    final expected = await _signature(
      secret: secret,
      method: method,
      path: path,
      body: body,
      timestamp: timestamp,
      nonce: nonce,
    );
    return _constantTimeEquals(
      utf8.encode(expected),
      utf8.encode(suppliedSignature),
    );
  }

  static Future<String> _signature({
    required List<int> secret,
    required String method,
    required String path,
    required String body,
    required int timestamp,
    required String nonce,
  }) async {
    if (secret.length != 32) {
      throw const FormatException('Ungültiger Geräteschlüssel.');
    }
    final bodyHash = await Sha256().hash(utf8.encode(body));
    final canonical = [
      timestamp,
      nonce,
      method.toUpperCase(),
      path,
      base64UrlEncode(bodyHash.bytes),
    ].join('\n');
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode(canonical),
      secretKey: SecretKey(secret),
    );
    return base64UrlEncode(mac.bytes);
  }

  static String _newNonce() {
    final random = Random.secure();
    return base64UrlEncode(List<int>.generate(18, (_) => random.nextInt(256)));
  }

  static bool _constantTimeEquals(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    var result = 0;
    for (var index = 0; index < left.length; index++) {
      result |= left[index] ^ right[index];
    }
    return result == 0;
  }
}
