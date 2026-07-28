import 'dart:convert';
import 'dart:io';

import 'models.dart';

class ChatSessionSummary {
  const ChatSessionSummary({
    required this.id,
    required this.preview,
    required this.updatedAt,
    required this.source,
  });

  final String id;
  final String preview;
  final DateTime updatedAt;

  /// One of `vscode`, `desktop`, `cli`, `unknown` — where the session was
  /// started from, so the phone can show the same hint the CLI's own
  /// `--resume` picker would.
  final String source;

  Map<String, Object?> toJson() => {
    'id': id,
    'preview': preview,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'source': source,
  };
}

abstract interface class SessionLister {
  Future<List<ChatSessionSummary>> list({
    required ChatTool tool,
    required String workspace,
    int limit = 15,
  });
}

class NullSessionLister implements SessionLister {
  const NullSessionLister();

  @override
  Future<List<ChatSessionSummary>> list({
    required ChatTool tool,
    required String workspace,
    int limit = 15,
  }) async => const [];
}

/// Reads Claude Code's and Codex's own on-disk session transcripts to build
/// a "recent chats" list scoped to one project folder, the same way each
/// CLI's own `--resume` picker would, including sessions started from an
/// IDE extension rather than this app.
class FileSessionLister implements SessionLister {
  FileSessionLister({
    required this.claudeProjectsDir,
    required this.codexSessionsDir,
  });

  final Directory claudeProjectsDir;
  final Directory codexSessionsDir;

  /// How many of the most recently modified session files to inspect before
  /// filtering by workspace. Keeps the scan bounded as history grows instead
  /// of reading every session file that has ever been written.
  static const _scanBudget = 80;

  @override
  Future<List<ChatSessionSummary>> list({
    required ChatTool tool,
    required String workspace,
    int limit = 15,
  }) async {
    final results = switch (tool) {
      ChatTool.claude => await _listClaude(workspace),
      ChatTool.codex => await _listCodex(workspace),
    };
    results.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return results.take(limit).toList();
  }

  Future<List<ChatSessionSummary>> _listClaude(String workspace) async {
    if (!await claudeProjectsDir.exists()) return const [];
    final files = <File>[];
    await for (final projectDir in claudeProjectsDir.list()) {
      if (projectDir is! Directory) continue;
      await for (final entity in projectDir.list()) {
        if (entity is File && entity.path.endsWith('.jsonl')) {
          files.add(entity);
        }
      }
    }
    final candidates = await _newestFirst(files, _scanBudget);
    final summaries = <ChatSessionSummary>[];
    for (final file in candidates) {
      final summary = await _readClaudeSession(file, workspace);
      if (summary != null) summaries.add(summary);
    }
    return summaries;
  }

  Future<ChatSessionSummary?> _readClaudeSession(
    File file,
    String workspace,
  ) async {
    final stat = await file.stat();
    final head = await _readHead(file, maxBytes: 65536);
    String? cwd;
    String? entrypoint;
    String? sessionId;
    String? preview;
    for (final line in const LineSplitter().convert(head)) {
      if (line.trim().isEmpty) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(line);
      } catch (_) {
        continue;
      }
      if (decoded is! Map<String, Object?>) continue;
      cwd ??= decoded['cwd'] as String?;
      entrypoint ??= decoded['entrypoint'] as String?;
      sessionId ??= decoded['sessionId'] as String?;
      if (preview == null && decoded['type'] == 'user') {
        preview = _firstText(decoded['message']);
      }
      if (cwd != null && entrypoint != null && preview != null) break;
    }
    if (cwd == null || !_samePath(cwd, workspace)) return null;
    return ChatSessionSummary(
      id: sessionId ?? _basenameWithoutExtension(file.path),
      preview: _truncate(preview),
      updatedAt: stat.modified,
      source: _sourceLabel(entrypoint),
    );
  }

  static String? _firstText(Object? message) {
    if (message is! Map<String, Object?>) return null;
    final content = message['content'];
    if (content is! List) return null;
    for (final item in content) {
      if (item is Map<String, Object?> && item['type'] == 'text') {
        final text = item['text'];
        if (text is String && text.trim().isNotEmpty) return text.trim();
      }
    }
    return null;
  }

  Future<List<ChatSessionSummary>> _listCodex(String workspace) async {
    if (!await codexSessionsDir.exists()) return const [];
    final files = await codexSessionsDir
        .list(recursive: true)
        .where((entity) => entity is File && entity.path.endsWith('.jsonl'))
        .cast<File>()
        .toList();
    final candidates = await _newestFirst(files, _scanBudget);
    final summaries = <ChatSessionSummary>[];
    for (final file in candidates) {
      final summary = await _readCodexSession(file, workspace);
      if (summary != null) summaries.add(summary);
    }
    return summaries;
  }

  Future<ChatSessionSummary?> _readCodexSession(
    File file,
    String workspace,
  ) async {
    final stat = await file.stat();
    final head = await _readHead(file, maxBytes: 200000);
    String? cwd;
    String? sessionId;
    String? originator;
    String? preview;
    for (final line in const LineSplitter().convert(head)) {
      if (line.trim().isEmpty) continue;
      Object? decoded;
      try {
        decoded = jsonDecode(line);
      } catch (_) {
        continue;
      }
      if (decoded is! Map<String, Object?>) continue;
      final payload = decoded['payload'];
      if (payload is! Map<String, Object?>) continue;
      if (decoded['type'] == 'session_meta') {
        cwd ??= payload['cwd'] as String?;
        sessionId ??= (payload['session_id'] ?? payload['id']) as String?;
        originator ??= payload['originator'] as String?;
      } else if (decoded['type'] == 'event_msg' &&
          payload['type'] == 'user_message') {
        final message = payload['message'];
        if (preview == null && message is String && message.trim().isNotEmpty) {
          preview = message.trim();
        }
      }
      if (cwd != null && sessionId != null && preview != null) break;
    }
    if (cwd == null || sessionId == null || !_samePath(cwd, workspace)) {
      return null;
    }
    return ChatSessionSummary(
      id: sessionId,
      preview: _truncate(preview),
      updatedAt: stat.modified,
      source: _sourceLabel(originator),
    );
  }

  static Future<List<File>> _newestFirst(List<File> files, int limit) async {
    final withStat = await Future.wait(
      files.map(
        (file) async => (file: file, modified: (await file.stat()).modified),
      ),
    );
    withStat.sort((a, b) => b.modified.compareTo(a.modified));
    return [for (final entry in withStat.take(limit)) entry.file];
  }

  static Future<String> _readHead(File file, {required int maxBytes}) async {
    final stream = file.openRead(0, maxBytes);
    return const Utf8Decoder(allowMalformed: true).bind(stream).join();
  }

  static bool _samePath(String a, String b) {
    return _stripTrailingSlash(a) == _stripTrailingSlash(b);
  }

  static String _stripTrailingSlash(String value) {
    return value.length > 1 && value.endsWith('/')
        ? value.substring(0, value.length - 1)
        : value;
  }

  static String _truncate(String? text, {int max = 140}) {
    final collapsed = (text ?? '(kein Vorschautext)')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (collapsed.length <= max) return collapsed;
    return '${collapsed.substring(0, max - 1)}…';
  }

  static String _sourceLabel(String? raw) {
    final value = raw?.toLowerCase() ?? '';
    if (value.contains('vscode')) return 'vscode';
    if (value.contains('desktop')) return 'desktop';
    if (value.contains('exec') ||
        value.contains('cli') ||
        value.contains('sdk')) {
      return 'cli';
    }
    return 'unknown';
  }

  static String _basenameWithoutExtension(String path) {
    final name = path.split(Platform.pathSeparator).last;
    return name.endsWith('.jsonl') ? name.substring(0, name.length - 6) : name;
  }
}
