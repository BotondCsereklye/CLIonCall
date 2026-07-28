import 'dart:convert';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:shelf/shelf.dart';

import 'actions.dart';
import 'chat.dart';
import 'models.dart';
import 'pairing_manager.dart';
import 'sessions.dart';
import 'usage.dart';
import 'workspace.dart';

class AgentApi {
  AgentApi({
    required this.pairingManager,
    required this.actionExecutor,
    required this.machineInfo,
    required this.workspaceStore,
    UsageReader? usageReader,
    ChatExecutor? chatExecutor,
    DirectoryBrowser? directoryBrowser,
    SessionLister? sessionLister,
    Clock? now,
  }) : usageReader = usageReader ?? UnavailableUsageReader(),
       chatExecutor = chatExecutor ?? const UnavailableChatExecutor(),
       directoryBrowser =
           directoryBrowser ?? const FileSystemDirectoryBrowser(),
       sessionLister = sessionLister ?? const NullSessionLister(),
       _now = now ?? DateTime.now;

  static const _maxBodyBytes = 4096;
  static const _maxChatMessageLength = 4000;
  final PairingManager pairingManager;
  final ActionExecutor actionExecutor;
  final MachineInfo machineInfo;
  final WorkspaceStore workspaceStore;
  final UsageReader usageReader;
  final ChatExecutor chatExecutor;
  final DirectoryBrowser directoryBrowser;
  final SessionLister sessionLister;
  final Clock _now;
  final Map<String, DateTime> _usedNonces = {};
  final List<DateTime> _recentActions = [];
  final List<DateTime> _recentChats = [];
  final Map<ChatTool, String?> _chatSessionIds = {};
  final Map<ChatTool, Future<void>> _chatGates = {};

  Future<Response> handler(Request request) async {
    try {
      if (request.method == 'GET' && request.url.path == 'v1/health') {
        return _health();
      }
      if (request.method == 'POST' && request.url.path == 'v1/pair') {
        return _pair(request);
      }
      if (request.method == 'GET' && request.url.path == 'v1/usage') {
        return _usage(request);
      }
      if (request.method == 'POST' &&
          request.url.pathSegments.length == 3 &&
          request.url.pathSegments[0] == 'v1' &&
          request.url.pathSegments[1] == 'actions') {
        return _action(request, request.url.pathSegments[2]);
      }
      if (request.method == 'GET' &&
          request.url.pathSegments.length == 4 &&
          request.url.pathSegments[0] == 'v1' &&
          request.url.pathSegments[1] == 'chat' &&
          request.url.pathSegments[3] == 'sessions') {
        return _chatSessions(request, request.url.pathSegments[2]);
      }
      if (request.method == 'POST' &&
          request.url.pathSegments.length == 3 &&
          request.url.pathSegments[0] == 'v1' &&
          request.url.pathSegments[1] == 'chat') {
        return _chat(request, request.url.pathSegments[2]);
      }
      if (request.method == 'GET' && request.url.path == 'v1/workspace') {
        return _getWorkspace(request);
      }
      if (request.method == 'POST' && request.url.path == 'v1/workspace') {
        return _setWorkspace(request);
      }
      if (request.method == 'POST' && request.url.path == 'v1/browse') {
        return _browse(request);
      }
      return _json(404, {'error': 'Nicht gefunden.'});
    } on _BodyTooLarge {
      return _json(413, {'error': 'Anfrage zu gross.'});
    } on FormatException {
      return _json(400, {'error': 'Ungültige Anfrage.'});
    } catch (_) {
      return _json(500, {'error': 'Interner Fehler.'});
    }
  }

  Future<Response> _health() async {
    return _json(200, {
      'status': 'ok',
      'paired': await pairingManager.isPaired,
      'name': machineInfo.name,
      'version': 1,
    });
  }

  Future<Response> _pair(Request request) async {
    final body = await _readBody(request);
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException();
    }
    final code = decoded['code'];
    final deviceName = decoded['deviceName'];
    final publicKey = decoded['clientPublicKey'];
    if (code is! String || deviceName is! String || publicKey is! String) {
      throw const FormatException();
    }
    try {
      final result = await pairingManager.pair(
        code: code,
        deviceName: deviceName,
        clientPublicKey: base64Decode(publicKey),
      );
      return _json(200, {
        'envelope': result.envelope.toJson(),
        'macAddress': machineInfo.macAddress,
        'broadcastAddress': machineInfo.broadcastAddress,
        'machineName': machineInfo.name,
      });
    } on PairingException catch (error) {
      return _json(403, {'error': error.message});
    }
  }

  Future<Response> _usage(Request request) async {
    const path = '/v1/usage';
    final authError = await _authFailureResponse(
      request,
      method: 'GET',
      path: path,
      body: '',
    );
    if (authError != null) return authError;
    return _json(200, (await usageReader.read()).toJson());
  }

  Future<Response> _action(Request request, String actionName) async {
    final body = await _readBody(request);
    final path = '/${request.url.path}';
    final authError = await _authFailureResponse(
      request,
      method: request.method,
      path: path,
      body: body,
    );
    if (authError != null) return authError;

    if (_recentActions.length >= 30) {
      return _json(429, {'error': 'Zu viele Anfragen.'});
    }
    final action = AgentAction.fromPath(actionName);
    if (action == null) {
      return _json(404, {'error': 'Unbekannte Aktion.'});
    }
    _recentActions.add(_now());
    await actionExecutor.execute(action);
    return _json(200, {'ok': true, 'action': action.name});
  }

  Future<Response> _chat(Request request, String toolName) async {
    final tool = ChatTool.fromPath(toolName);
    if (tool == null) {
      return _json(404, {'error': 'Unbekanntes Werkzeug.'});
    }
    final body = await _readBody(request);
    final path = '/${request.url.path}';
    final authError = await _authFailureResponse(
      request,
      method: request.method,
      path: path,
      body: body,
    );
    if (authError != null) return authError;

    if (_recentChats.length >= 6) {
      return _json(429, {'error': 'Zu viele Anfragen.'});
    }
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw const FormatException();
    }
    if (decoded is! Map<String, Object?>) {
      throw const FormatException();
    }
    final rawMessage = decoded['message'];
    final reset = decoded['reset'] == true;
    final rawResumeSessionId = decoded['resumeSessionId'];
    final resumeSessionId =
        rawResumeSessionId is String && rawResumeSessionId.trim().isNotEmpty
        ? rawResumeSessionId.trim()
        : null;
    final message = rawMessage is String ? rawMessage.trim() : '';
    final messageProvided = rawMessage is String && message.isNotEmpty;
    if (message.length > _maxChatMessageLength ||
        (!reset && resumeSessionId == null && !messageProvided)) {
      return _json(400, {'error': 'Ungültige Nachricht.'});
    }

    _recentChats.add(_now());
    final gate = _chatGates[tool] ?? Future<void>.value();
    final work = gate.then(
      (_) => _runChat(tool, message, reset, resumeSessionId),
    );
    _chatGates[tool] = work.then((_) {}, onError: (_) {});
    return work;
  }

  Future<Response> _runChat(
    ChatTool tool,
    String message,
    bool reset,
    String? resumeSessionId,
  ) async {
    if (reset) {
      _chatSessionIds[tool] = null;
    } else if (resumeSessionId != null) {
      _chatSessionIds[tool] = resumeSessionId;
    }
    if (message.isEmpty) {
      return _json(200, {'reply': '', 'isError': false});
    }
    try {
      final reply = await chatExecutor.send(
        tool: tool,
        message: message,
        sessionId: _chatSessionIds[tool],
      );
      _chatSessionIds[tool] = reply.sessionId;
      return _json(200, {'reply': reply.text, 'isError': reply.isError});
    } on ChatException catch (error) {
      return _json(502, {'error': error.message});
    }
  }

  Future<Response> _chatSessions(Request request, String toolName) async {
    final tool = ChatTool.fromPath(toolName);
    if (tool == null) {
      return _json(404, {'error': 'Unbekanntes Werkzeug.'});
    }
    final path = '/${request.url.path}';
    final authError = await _authFailureResponse(
      request,
      method: 'GET',
      path: path,
      body: '',
    );
    if (authError != null) return authError;
    final workspace = await workspaceStore.read();
    final sessions = await sessionLister.list(tool: tool, workspace: workspace);
    return _json(200, {
      'sessions': [for (final session in sessions) session.toJson()],
    });
  }

  Future<Response> _getWorkspace(Request request) async {
    final authError = await _authFailureResponse(
      request,
      method: 'GET',
      path: '/v1/workspace',
      body: '',
    );
    if (authError != null) return authError;
    return _json(200, {'path': await workspaceStore.read()});
  }

  Future<Response> _setWorkspace(Request request) async {
    final body = await _readBody(request);
    final authError = await _authFailureResponse(
      request,
      method: 'POST',
      path: '/v1/workspace',
      body: body,
    );
    if (authError != null) return authError;
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw const FormatException();
    }
    if (decoded is! Map<String, Object?>) {
      throw const FormatException();
    }
    final path = decoded['path'];
    if (path is! String || path.trim().isEmpty || !path.startsWith('/')) {
      return _json(400, {'error': 'Ungültiger Pfad.'});
    }
    final trimmed = path.trim();
    if (!await directoryBrowser.exists(trimmed)) {
      return _json(404, {'error': 'Ordner nicht gefunden.'});
    }
    await workspaceStore.write(trimmed);
    return _json(200, {'path': trimmed});
  }

  Future<Response> _browse(Request request) async {
    final body = await _readBody(request);
    final authError = await _authFailureResponse(
      request,
      method: 'POST',
      path: '/v1/browse',
      body: body,
    );
    if (authError != null) return authError;
    var path = await workspaceStore.read();
    if (body.trim().isNotEmpty) {
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        throw const FormatException();
      }
      if (decoded is! Map<String, Object?>) {
        throw const FormatException();
      }
      final requested = decoded['path'];
      if (requested is String && requested.trim().isNotEmpty) {
        path = requested.trim();
      }
    }
    try {
      final listing = await directoryBrowser.list(path);
      return _json(200, listing.toJson());
    } on FormatException catch (error) {
      return _json(404, {'error': error.message});
    }
  }

  Future<Response?> _authFailureResponse(
    Request request, {
    required String method,
    required String path,
    required String body,
  }) async {
    final device = await pairingManager.store.read();
    if (device == null) {
      return _json(401, {'error': 'Nicht gekoppelt.'});
    }
    final valid = await RequestSigner.verify(
      secret: device.secret,
      method: method,
      path: path,
      body: body,
      headers: request.headers,
      now: _now().toUtc(),
    );
    final nonce = request.headers[RequestSigner.nonceHeader];
    _pruneSecurityState();
    if (!valid || nonce == null || _usedNonces.containsKey(nonce)) {
      return _json(401, {'error': 'Nicht autorisiert.'});
    }
    _usedNonces[nonce] = _now();
    return null;
  }

  void _pruneSecurityState() {
    final nonceCutoff = _now().subtract(const Duration(minutes: 2));
    _usedNonces.removeWhere((_, usedAt) => usedAt.isBefore(nonceCutoff));
    final actionCutoff = _now().subtract(const Duration(minutes: 1));
    _recentActions.removeWhere((usedAt) => usedAt.isBefore(actionCutoff));
    _recentChats.removeWhere((usedAt) => usedAt.isBefore(actionCutoff));
  }

  static Future<String> _readBody(Request request) async {
    final bytes = <int>[];
    await for (final chunk in request.read()) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBodyBytes) throw const _BodyTooLarge();
    }
    return utf8.decode(bytes);
  }

  static Response _json(int status, Map<String, Object?> body) {
    return Response(
      status,
      body: jsonEncode(body),
      headers: const {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        'x-content-type-options': 'nosniff',
      },
    );
  }
}

class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}
