import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:args/args.dart';
import 'package:mac_agent/mac_agent.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('port', defaultsTo: '41234')
    ..addOption('workspace', defaultsTo: Directory.current.path)
    ..addFlag(
      'pair',
      abbr: 'p',
      help: 'Öffnet ein neues 10-minütiges Pairing-Fenster.',
      negatable: false,
    )
    ..addFlag('help', abbr: 'h', negatable: false);
  final options = parser.parse(arguments);
  if (options.flag('help')) {
    stdout.writeln('Codex On Call Mac-Helfer\n\n${parser.usage}');
    return;
  }

  final port = int.tryParse(options.option('port') ?? '');
  if (port == null || port < 1024 || port > 65535) {
    stderr.writeln('Ungültiger Port.');
    exitCode = 64;
    return;
  }
  final workspace = Directory(options.option('workspace')!).absolute;
  if (!await workspace.exists()) {
    stderr.writeln('Der Workspace existiert nicht: ${workspace.path}');
    exitCode = 64;
    return;
  }

  final deviceFile = FileDeviceStore.defaultFile(Platform.environment);
  final pairingRequest = File('${deviceFile.parent.path}/request-pairing');
  final pairingWasRequested = await pairingRequest.exists();
  if (pairingWasRequested) {
    await pairingRequest.delete();
  }
  final store = FileDeviceStore(deviceFile);
  final hasDevice = await store.read() != null;
  final pairingEnabled =
      options.flag('pair') || pairingWasRequested || !hasDevice;
  final pairingCode = pairingEnabled ? _newPairingCode() : null;
  final expiresAt = pairingEnabled
      ? DateTime.now().add(const Duration(minutes: 10))
      : null;
  final resolver = const MacMachineInfoResolver();
  final machineInfo = await resolver.resolve();
  final localAddress = await resolver.localAddress();
  final manager = PairingManager(
    store: store,
    pairingCode: pairingCode,
    pairingExpiresAt: expiresAt,
  );
  final supportDir =
      '${Platform.environment['HOME']}/Library/Application Support/CodexOnCall';
  final workspaceStore = FileWorkspaceStore(
    file: File('$supportDir/workspace.txt'),
    fallback: workspace.path,
  );
  final api = AgentApi(
    pairingManager: manager,
    actionExecutor: MacActionExecutor(workspaceStore: workspaceStore),
    machineInfo: machineInfo,
    workspaceStore: workspaceStore,
    chatExecutor: CliChatExecutor(workspaceStore: workspaceStore),
    sessionLister: FileSessionLister(
      claudeProjectsDir: Directory(
        '${Platform.environment['HOME']}/.claude/projects',
      ),
      codexSessionsDir: Directory(
        '${Platform.environment['HOME']}/.codex/sessions',
      ),
    ),
    usageReader: LocalUsageReader(
      codexSessionsDirectory: Directory(
        '${Platform.environment['HOME']}/.codex/sessions',
      ),
      claudeDesktopHistoryFile: File(
        '${Platform.environment['HOME']}/Library/Application Support/Claude/plan-usage-history.json',
      ),
      claudeUsageFile: File(
        '${Platform.environment['HOME']}/Library/Application Support/CodexOnCall/claude-usage.json',
      ),
    ),
  );
  final server = await shelf_io.serve(
    api.handler,
    InternetAddress.anyIPv4,
    port,
    shared: false,
  );

  stdout.writeln('Codex On Call läuft auf http://$localAddress:$port');
  if (pairingCode != null) {
    stdout.writeln('PAIRING_CODE=$pairingCode');
    stdout.writeln('Der Code ist 10 Minuten gültig und nur einmal nutzbar.');
  } else {
    stdout.writeln('Handy gekoppelt. Kein Pairing-Fenster geöffnet.');
  }

  Future<void> stop() async {
    await server.close(force: true);
    exit(0);
  }

  ProcessSignal.sigint.watch().listen((_) => stop());
  ProcessSignal.sigterm.watch().listen((_) => stop());
}

String _newPairingCode() {
  return '${100000 + Random.secure().nextInt(900000)}';
}
