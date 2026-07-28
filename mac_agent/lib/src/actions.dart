import 'dart:io';

import 'models.dart';
import 'workspace.dart';

abstract interface class ActionExecutor {
  Future<void> execute(AgentAction action);
}

abstract interface class CommandRunner {
  Future<int> run(String executable, List<String> arguments);
  Future<bool> appExists(String applicationName);
}

class SystemCommandRunner implements CommandRunner {
  const SystemCommandRunner();

  @override
  Future<bool> appExists(String applicationName) async {
    return await run('/usr/bin/open', ['-Ra', applicationName]) == 0;
  }

  @override
  Future<int> run(String executable, List<String> arguments) async {
    final result = await Process.run(executable, arguments);
    return result.exitCode;
  }
}

class MacActionExecutor implements ActionExecutor {
  MacActionExecutor({
    CommandRunner? runner,
    required this.workspaceStore,
    this.codexPath = '/opt/homebrew/bin/codex',
    this.claudePath = '/opt/homebrew/bin/claude',
  }) : runner = runner ?? const SystemCommandRunner();

  final CommandRunner runner;
  final WorkspaceStore workspaceStore;
  final String codexPath;
  final String claudePath;

  @override
  Future<void> execute(AgentAction action) async {
    switch (action) {
      case AgentAction.wake:
        await _run('/usr/bin/caffeinate', ['-u', '-t', '1']);
      case AgentAction.codex:
        await _openTool('Codex', codexPath);
      case AgentAction.claude:
        await _openTool('Claude', claudePath);
      case AgentAction.all:
        await _run('/usr/bin/caffeinate', ['-u', '-t', '1']);
        await _openTool('Codex', codexPath);
        await _openTool('Claude', claudePath);
    }
  }

  Future<void> _openTool(String applicationName, String cliPath) async {
    if (await runner.appExists(applicationName)) {
      await _run('/usr/bin/open', ['-a', applicationName]);
      return;
    }
    final workspace = await workspaceStore.read();
    final shellCommand =
        'cd ${_shellQuote(workspace)} && exec ${_shellQuote(cliPath)}';
    final appleScript =
        'tell application "Terminal"\n'
        'activate\n'
        'do script "${_appleScriptQuote(shellCommand)}"\n'
        'end tell';
    await _run('/usr/bin/osascript', ['-e', appleScript]);
  }

  Future<void> _run(String executable, List<String> arguments) async {
    final exitCode = await runner.run(executable, arguments);
    if (exitCode != 0) {
      throw StateError('Aktion konnte nicht ausgeführt werden.');
    }
  }

  static String _shellQuote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  static String _appleScriptQuote(String value) {
    return value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  }
}
