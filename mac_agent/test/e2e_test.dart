import 'dart:convert';
import 'dart:io';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:http/http.dart' as http;
import 'package:mac_agent/mac_agent.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

void main() {
  test('phone pairs and starts the allowlisted all action over HTTP', () async {
    final actions = _RecordingExecutor();
    final store = MemoryDeviceStore();
    final api = AgentApi(
      pairingManager: PairingManager(
        store: store,
        pairingCode: '482913',
        pairingExpiresAt: DateTime.now().add(const Duration(minutes: 1)),
      ),
      actionExecutor: actions,
      machineInfo: const MachineInfo(
        name: 'E2E Mac',
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '127.255.255.255',
      ),
      workspaceStore: MemoryWorkspaceStore('/tmp'),
    );
    final server = await shelf_io.serve(
      api.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    final endpoint = 'http://127.0.0.1:${server.port}';
    final session = await PairingClientSession.create();

    final pairResponse = await http.post(
      Uri.parse('$endpoint/v1/pair'),
      headers: const {'content-type': 'application/json'},
      body: jsonEncode({
        'code': '482913',
        'deviceName': 'E2E Phone',
        'clientPublicKey': base64Encode(session.publicKeyBytes),
      }),
    );
    expect(pairResponse.statusCode, 200);
    final pairJson = jsonDecode(pairResponse.body) as Map<String, dynamic>;
    final envelope = PairingEnvelope.fromJson(
      (pairJson['envelope'] as Map<String, dynamic>).cast<String, Object?>(),
    );
    final secret = await session.decrypt(envelope);

    const path = '/v1/actions/all';
    const body = '{}';
    final signature = await RequestSigner.createHeaders(
      secret: secret,
      method: 'POST',
      path: path,
      body: body,
    );
    final actionResponse = await http.post(
      Uri.parse('$endpoint$path'),
      headers: {'content-type': 'application/json', ...signature},
      body: body,
    );

    expect(actionResponse.statusCode, 200);
    expect(actions.actions, [AgentAction.all]);
  });
}

class _RecordingExecutor implements ActionExecutor {
  final List<AgentAction> actions = [];

  @override
  Future<void> execute(AgentAction action) async => actions.add(action);
}
