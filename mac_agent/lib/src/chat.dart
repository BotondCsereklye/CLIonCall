import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'workspace.dart';

class ChatReply {
  const ChatReply({required this.text, this.sessionId, this.isError = false});

  final String text;
  final String? sessionId;
  final bool isError;
}

class ChatException implements Exception {
  const ChatException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ChatExecutor {
  Future<ChatReply> send({
    required ChatTool tool,
    required String message,
    String? sessionId,
  });
}

class UnavailableChatExecutor implements ChatExecutor {
  const UnavailableChatExecutor();

  @override
  Future<ChatReply> send({
    required ChatTool tool,
    required String message,
    String? sessionId,
  }) {
    throw const ChatException('Chat ist auf diesem Helfer nicht eingerichtet.');
  }
}

class ChatProcessResult {
  const ChatProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
}

abstract interface class ChatProcessRunner {
  Future<ChatProcessResult> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required String input,
    required Duration timeout,
  });
}

class SystemChatProcessRunner implements ChatProcessRunner {
  const SystemChatProcessRunner();

  @override
  Future<ChatProcessResult> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required String input,
    required Duration timeout,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
    process.stdin.add(utf8.encode(input));
    final inputClosed = process.stdin.close().onError<IOException>((
      error,
      stack,
    ) {
      // A CLI can exit before reading stdin. Its exit code and stderr follow.
    });
    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    var timedOut = false;
    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        timedOut = true;
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await inputClosed;
    return ChatProcessResult(
      exitCode: exitCode,
      stdout: await stdoutFuture,
      stderr: await stderrFuture,
      timedOut: timedOut,
    );
  }
}

/// Talks to the interactive `claude`/`codex` CLIs in their non-interactive
/// "print"/"exec" modes so a single chat turn can be run headlessly and its
/// reply captured. Conversations are continued via each CLI's own session
/// resume flag using the session id the previous turn returned.
class CliChatExecutor implements ChatExecutor {
  CliChatExecutor({
    required this.workspaceStore,
    this.claudePath = '/opt/homebrew/bin/claude',
    this.codexPath = '/opt/homebrew/bin/codex',
    ChatProcessRunner? processRunner,
    this.timeout = const Duration(seconds: 120),
  }) : processRunner = processRunner ?? const SystemChatProcessRunner();

  final WorkspaceStore workspaceStore;
  final String claudePath;
  final String codexPath;
  final ChatProcessRunner processRunner;
  final Duration timeout;

  @override
  Future<ChatReply> send({
    required ChatTool tool,
    required String message,
    String? sessionId,
  }) {
    return switch (tool) {
      ChatTool.claude => _sendClaude(message, sessionId),
      ChatTool.codex => _sendCodex(message, sessionId),
    };
  }

  Future<ChatReply> _sendClaude(String message, String? sessionId) async {
    final result = await processRunner.run(
      claudePath,
      [
        '-p',
        '--output-format',
        'json',
        '--tools',
        '',
        if (sessionId != null) '--resume=$sessionId',
      ],
      workingDirectory: await workspaceStore.read(),
      input: message,
      timeout: timeout,
    );
    if (result.timedOut) {
      throw const ChatException('Claude hat nicht rechtzeitig geantwortet.');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(result.stdout);
    } catch (_) {
      decoded = null;
    }
    final text = decoded is Map<String, Object?> ? decoded['result'] : null;
    if (decoded is! Map<String, Object?> || text is! String) {
      throw ChatException(_failureMessage(result));
    }
    final newSessionId = decoded['session_id'];
    return ChatReply(
      text: text,
      sessionId: newSessionId is String ? newSessionId : sessionId,
      isError: decoded['is_error'] == true,
    );
  }

  Future<ChatReply> _sendCodex(String message, String? sessionId) async {
    final result = await processRunner.run(
      codexPath,
      [
        'exec',
        if (sessionId != null) 'resume',
        '--json',
        '--skip-git-repo-check',
        if (sessionId == null) ...['--sandbox', 'read-only'],
        '--',
        ?sessionId,
        '-',
      ],
      workingDirectory: await workspaceStore.read(),
      input: message,
      timeout: timeout,
    );
    if (result.timedOut) {
      throw const ChatException('Codex hat nicht rechtzeitig geantwortet.');
    }
    var newSessionId = sessionId;
    String? replyText;
    var turnFailed = false;
    for (final line in const LineSplitter().convert(result.stdout)) {
      if (line.trim().isEmpty) continue;
      Object? event;
      try {
        event = jsonDecode(line);
      } catch (_) {
        continue;
      }
      if (event is! Map<String, Object?>) continue;
      switch (event['type']) {
        case 'thread.started':
          final id = event['thread_id'];
          if (id is String) newSessionId = id;
        case 'item.completed':
          final item = event['item'];
          if (item is Map<String, Object?> && item['type'] == 'agent_message') {
            final text = item['text'];
            if (text is String) replyText = text;
          }
        case 'turn.failed':
          turnFailed = true;
      }
    }
    if (replyText == null || turnFailed || result.exitCode != 0) {
      throw ChatException(_failureMessage(result));
    }
    return ChatReply(text: replyText, sessionId: newSessionId);
  }

  String _failureMessage(ChatProcessResult result) {
    final lines = result.stderr
        .trim()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.isNotEmpty) return lines.last;
    return 'Unbekannter Fehler (Exit-Code ${result.exitCode}).';
  }
}
