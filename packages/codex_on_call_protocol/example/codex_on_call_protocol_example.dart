import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';

Future<void> main() async {
  final session = await PairingClientSession.create();
  print('Pairing-Public-Key: ${session.publicKeyBytes.length} Bytes');
}
