import 'dart:convert';
import 'dart:io';

import 'package:codex_on_call_protocol/codex_on_call_protocol.dart';
import 'package:mac_agent/mac_agent.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 7, 25, 12);

  group('PairingManager', () {
    test('rejects a wrong code and accepts the displayed code once', () async {
      final store = MemoryDeviceStore();
      final manager = PairingManager(
        store: store,
        pairingCode: '482913',
        pairingExpiresAt: now.add(const Duration(minutes: 10)),
        now: () => now,
        secretFactory: () => List<int>.filled(32, 9),
      );
      final client = await PairingClientSession.create();

      await expectLater(
        manager.pair(
          code: '000000',
          deviceName: 'Test phone',
          clientPublicKey: client.publicKeyBytes,
        ),
        throwsA(isA<PairingException>()),
      );

      final result = await manager.pair(
        code: '482913',
        deviceName: 'Test phone',
        clientPublicKey: client.publicKeyBytes,
      );
      expect(await client.decrypt(result.envelope), List<int>.filled(32, 9));
      expect((await store.read())?.deviceName, 'Test phone');

      await expectLater(
        manager.pair(
          code: '482913',
          deviceName: 'Another phone',
          clientPublicKey: client.publicKeyBytes,
        ),
        throwsA(isA<PairingException>()),
      );
    });

    test('rejects an expired pairing code', () async {
      final client = await PairingClientSession.create();
      final manager = PairingManager(
        store: MemoryDeviceStore(),
        pairingCode: '482913',
        pairingExpiresAt: now.subtract(const Duration(seconds: 1)),
        now: () => now,
      );

      await expectLater(
        manager.pair(
          code: '482913',
          deviceName: 'Phone',
          clientPublicKey: client.publicKeyBytes,
        ),
        throwsA(isA<PairingException>()),
      );
    });

    test(
      'rate limits guesses and accepts at most one concurrent pair',
      () async {
        final manager = PairingManager(
          store: MemoryDeviceStore(),
          pairingCode: '482913',
          pairingExpiresAt: now.add(const Duration(minutes: 10)),
          now: () => now,
        );
        final client = await PairingClientSession.create();

        for (var attempt = 0; attempt < 10; attempt++) {
          await expectLater(
            manager.pair(
              code: '000000',
              deviceName: 'Guess',
              clientPublicKey: client.publicKeyBytes,
            ),
            throwsA(isA<PairingException>()),
          );
        }
        await expectLater(
          manager.pair(
            code: '482913',
            deviceName: 'Correct after guesses',
            clientPublicKey: client.publicKeyBytes,
          ),
          throwsA(isA<PairingException>()),
        );

        final concurrentManager = PairingManager(
          store: MemoryDeviceStore(),
          pairingCode: '482913',
          pairingExpiresAt: now.add(const Duration(minutes: 10)),
          now: () => now,
        );
        final results = await Future.wait(
          [
            concurrentManager.pair(
              code: '482913',
              deviceName: 'Phone A',
              clientPublicKey: client.publicKeyBytes,
            ),
            concurrentManager.pair(
              code: '482913',
              deviceName: 'Phone B',
              clientPublicKey: client.publicKeyBytes,
            ),
          ].map((future) async {
            try {
              await future;
              return true;
            } on PairingException {
              return false;
            }
          }),
        );
        expect(results.where((paired) => paired), hasLength(1));
      },
    );
  });

  group('AgentApi', () {
    late MemoryDeviceStore store;
    late RecordingActionExecutor actions;
    late AgentApi api;

    setUp(() async {
      store = MemoryDeviceStore(
        PairedDevice(deviceName: 'Phone', secret: List<int>.filled(32, 3)),
      );
      actions = RecordingActionExecutor();
      api = AgentApi(
        pairingManager: PairingManager(
          store: store,
          pairingCode: null,
          pairingExpiresAt: null,
          now: () => now,
        ),
        actionExecutor: actions,
        machineInfo: const MachineInfo(
          name: 'Test Mac',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        workspaceStore: MemoryWorkspaceStore('/tmp'),
        now: () => now,
      );
    });

    test('health is available without authentication', () async {
      final response = await api.handler(
        Request('GET', Uri.parse('http://localhost/v1/health')),
      );
      final json =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;

      expect(response.statusCode, 200);
      expect(json['paired'], isTrue);
      expect(json['name'], 'Test Mac');
    });

    test('runs only a correctly signed allowlisted action', () async {
      const path = '/v1/actions/all';
      const body = '{}';
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'POST',
        path: path,
        body: body,
        now: now,
        nonce: 'api-test-nonce',
      );

      final response = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$path'),
          headers: headers,
          body: body,
        ),
      );

      expect(response.statusCode, 200);
      expect(actions.executed, [AgentAction.all]);
    });

    test('returns authenticated usage snapshots', () async {
      const path = '/v1/usage';
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'GET',
        path: path,
        body: '',
        now: now,
        nonce: 'usage-test-nonce',
      );
      api = AgentApi(
        pairingManager: PairingManager(
          store: store,
          pairingCode: null,
          pairingExpiresAt: null,
          now: () => now,
        ),
        actionExecutor: actions,
        machineInfo: const MachineInfo(
          name: 'Test Mac',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        workspaceStore: MemoryWorkspaceStore('/tmp'),
        usageReader: _FixedUsageReader(now),
        now: () => now,
      );

      final response = await api.handler(
        Request('GET', Uri.parse('http://localhost$path'), headers: headers),
      );
      final payload =
          jsonDecode(await response.readAsString()) as Map<String, dynamic>;

      expect(response.statusCode, 200);
      expect(payload['providers'][0]['remainingPercent'], 17);
      expect(payload['providers'][1]['status'], 'unavailable');
    });

    test('rejects missing auth, replay, and unknown actions', () async {
      final missingAuth = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/actions/wake'),
          body: '{}',
        ),
      );
      expect(missingAuth.statusCode, 401);

      const path = '/v1/actions/wake';
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'POST',
        path: path,
        body: '{}',
        now: now,
        nonce: 'replayed-nonce',
      );
      final first = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$path'),
          headers: headers,
          body: '{}',
        ),
      );
      final replay = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$path'),
          headers: headers,
          body: '{}',
        ),
      );
      expect(first.statusCode, 200);
      expect(replay.statusCode, 401);

      const unknownPath = '/v1/actions/shell';
      final unknownHeaders = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'POST',
        path: unknownPath,
        body: '{}',
        now: now,
        nonce: 'unknown-action-nonce',
      );
      final unknown = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$unknownPath'),
          headers: unknownHeaders,
          body: '{}',
        ),
      );
      expect(unknown.statusCode, 404);
    });
  });

  group('AgentApi chat', () {
    late MemoryDeviceStore store;
    late RecordingChatExecutor chat;
    late AgentApi api;

    setUp(() async {
      store = MemoryDeviceStore(
        PairedDevice(deviceName: 'Phone', secret: List<int>.filled(32, 3)),
      );
      chat = RecordingChatExecutor();
      api = AgentApi(
        pairingManager: PairingManager(
          store: store,
          pairingCode: null,
          pairingExpiresAt: null,
          now: () => now,
        ),
        actionExecutor: RecordingActionExecutor(),
        machineInfo: const MachineInfo(
          name: 'Test Mac',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        workspaceStore: MemoryWorkspaceStore('/tmp'),
        chatExecutor: chat,
        now: () => now,
      );
    });

    Future<Response> postChat(
      String tool,
      Map<String, Object?> body, {
      String nonce = 'chat-nonce',
    }) async {
      final path = '/v1/chat/$tool';
      final encoded = jsonEncode(body);
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'POST',
        path: path,
        body: encoded,
        now: now,
        nonce: nonce,
      );
      return api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$path'),
          headers: headers,
          body: encoded,
        ),
      );
    }

    test(
      'sends a message and carries the returned session id forward',
      () async {
        chat.nextReply = const ChatReply(text: 'Hallo!', sessionId: 'abc-123');

        final response = await postChat('claude', {
          'message': 'Hi',
        }, nonce: 'chat-nonce-1');
        final payload =
            jsonDecode(await response.readAsString()) as Map<String, Object?>;

        expect(response.statusCode, 200);
        expect(payload['reply'], 'Hallo!');
        expect(chat.calls.single.sessionId, isNull);

        chat.nextReply = const ChatReply(
          text: 'Nochmal Hallo!',
          sessionId: 'abc-123',
        );
        await postChat('claude', {
          'message': 'Und jetzt?',
        }, nonce: 'chat-nonce-2');

        expect(chat.calls[1].sessionId, 'abc-123');
      },
    );

    test('reset clears the session without calling the executor', () async {
      chat.nextReply = const ChatReply(text: 'Hallo!', sessionId: 'abc-123');
      await postChat('codex', {'message': 'Hi'}, nonce: 'chat-reset-1');
      expect(chat.calls, hasLength(1));

      final response = await postChat('codex', {
        'reset': true,
      }, nonce: 'chat-reset-2');
      final payload =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;

      expect(response.statusCode, 200);
      expect(payload['reply'], '');
      expect(chat.calls, hasLength(1));

      chat.nextReply = const ChatReply(text: 'Neu', sessionId: 'new-session');
      await postChat('codex', {'message': 'Hi wieder'}, nonce: 'chat-reset-3');
      expect(chat.calls.last.sessionId, isNull);
    });

    test('surfaces CLI failures as 502 with the error message', () async {
      chat.error = const ChatException('Codex ist nicht angemeldet.');

      final response = await postChat('codex', {
        'message': 'Hi',
      }, nonce: 'chat-fail');
      final payload =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;

      expect(response.statusCode, 502);
      expect(payload['error'], 'Codex ist nicht angemeldet.');
    });

    test('rejects an unknown tool, empty messages, and missing auth', () async {
      final unknownTool = await postChat('gemini', {
        'message': 'Hi',
      }, nonce: 'chat-unknown');
      expect(unknownTool.statusCode, 404);

      final emptyMessage = await postChat('claude', {
        'message': '   ',
      }, nonce: 'chat-empty');
      expect(emptyMessage.statusCode, 400);

      final missingAuth = await api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/chat/claude'),
          body: '{"message":"Hi"}',
        ),
      );
      expect(missingAuth.statusCode, 401);
    });

    test(
      'resumeSessionId switches session without a CLI call when empty',
      () async {
        chat.nextReply = const ChatReply(text: 'Hallo!', sessionId: 'abc-123');
        await postChat('claude', {'message': 'Hi'}, nonce: 'chat-pre-resume');
        expect(chat.calls, hasLength(1));

        final response = await postChat('claude', {
          'resumeSessionId': 'picked-from-history',
        }, nonce: 'chat-resume-only');
        expect(response.statusCode, 200);
        expect(chat.calls, hasLength(1));

        chat.nextReply = const ChatReply(
          text: 'Weiter',
          sessionId: 'still-there',
        );
        await postChat('claude', {
          'message': 'Und jetzt?',
        }, nonce: 'chat-after-resume');
        expect(chat.calls.last.sessionId, 'picked-from-history');
      },
    );
  });

  group('AgentApi chatSessions and workspace', () {
    late MemoryDeviceStore store;
    late RecordingSessionLister sessions;
    late MemoryWorkspaceStore workspaceStore;
    late FakeDirectoryBrowser browser;
    late AgentApi api;

    Future<Response> signedGet(String path, {String nonce = 'ws-nonce'}) async {
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'GET',
        path: path,
        body: '',
        now: now,
        nonce: nonce,
      );
      return api.handler(
        Request('GET', Uri.parse('http://localhost$path'), headers: headers),
      );
    }

    Future<Response> signedPost(
      String path,
      Map<String, Object?> body, {
      String nonce = 'ws-nonce',
    }) async {
      final encoded = jsonEncode(body);
      final headers = await RequestSigner.createHeaders(
        secret: List<int>.filled(32, 3),
        method: 'POST',
        path: path,
        body: encoded,
        now: now,
        nonce: nonce,
      );
      return api.handler(
        Request(
          'POST',
          Uri.parse('http://localhost$path'),
          headers: headers,
          body: encoded,
        ),
      );
    }

    setUp(() async {
      store = MemoryDeviceStore(
        PairedDevice(deviceName: 'Phone', secret: List<int>.filled(32, 3)),
      );
      sessions = RecordingSessionLister();
      workspaceStore = MemoryWorkspaceStore(
        '/tmp/codex-on-call-test/My Project',
      );
      browser = FakeDirectoryBrowser();
      api = AgentApi(
        pairingManager: PairingManager(
          store: store,
          pairingCode: null,
          pairingExpiresAt: null,
          now: () => now,
        ),
        actionExecutor: RecordingActionExecutor(),
        machineInfo: const MachineInfo(
          name: 'Test Mac',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
        workspaceStore: workspaceStore,
        sessionLister: sessions,
        directoryBrowser: browser,
        now: () => now,
      );
    });

    test('lists sessions for the current workspace', () async {
      sessions.nextResult = [
        ChatSessionSummary(
          id: 'abc',
          preview: 'Baue das Feature',
          updatedAt: DateTime.utc(2026, 7, 28),
          source: 'vscode',
        ),
      ];

      final response = await signedGet(
        '/v1/chat/claude/sessions',
        nonce: 'sessions-nonce',
      );
      final payload =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;

      expect(response.statusCode, 200);
      expect(sessions.requestedWorkspace, '/tmp/codex-on-call-test/My Project');
      expect(sessions.requestedTool, ChatTool.claude);
      expect((payload['sessions'] as List).single, {
        'id': 'abc',
        'preview': 'Baue das Feature',
        'updatedAt': '2026-07-28T00:00:00.000Z',
        'source': 'vscode',
      });
    });

    test('reads and writes the current workspace', () async {
      final read = await signedGet('/v1/workspace', nonce: 'ws-read-1');
      expect(jsonDecode(await read.readAsString()), {
        'path': '/tmp/codex-on-call-test/My Project',
      });

      final written = await signedPost('/v1/workspace', {
        'path': '/tmp/codex-on-call-test/Other Project',
      }, nonce: 'ws-write');
      expect(written.statusCode, 200);
      expect(
        await workspaceStore.read(),
        '/tmp/codex-on-call-test/Other Project',
      );
    });

    test('rejects a workspace path that does not exist', () async {
      final response = await signedPost('/v1/workspace', {
        'path': '/tmp/codex-on-call-test/Ghost',
      }, nonce: 'ws-missing');
      expect(response.statusCode, 404);
      expect(await workspaceStore.read(), '/tmp/codex-on-call-test/My Project');
    });

    test('browses the current workspace by default and a given path', () async {
      browser.listings['/tmp/codex-on-call-test/My Project'] =
          const DirectoryListing(
            path: '/tmp/codex-on-call-test/My Project',
            parent: '/tmp/codex-on-call-test',
            entries: [
              DirectoryEntry(
                name: 'src',
                path: '/tmp/codex-on-call-test/My Project/src',
              ),
            ],
          );

      final response = await signedPost(
        '/v1/browse',
        {},
        nonce: 'browse-default',
      );
      final payload =
          jsonDecode(await response.readAsString()) as Map<String, Object?>;

      expect(response.statusCode, 200);
      expect(payload['path'], '/tmp/codex-on-call-test/My Project');
      expect((payload['entries'] as List).single, {
        'name': 'src',
        'path': '/tmp/codex-on-call-test/My Project/src',
      });
    });
  });

  group('MacActionExecutor', () {
    test('all wakes the Mac and opens only Codex and Claude', () async {
      final runner = RecordingCommandRunner(
        appAvailability: {'Codex': true, 'Claude': true},
      );
      final executor = MacActionExecutor(
        runner: runner,
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
      );

      await executor.execute(AgentAction.all);

      expect(
        runner.commands,
        containsAllInOrder([
          const RecordedCommand('/usr/bin/caffeinate', ['-u', '-t', '1']),
          const RecordedCommand('/usr/bin/open', ['-a', 'Codex']),
          const RecordedCommand('/usr/bin/open', ['-a', 'Claude']),
        ]),
      );
    });
  });

  test('parses the Wi-Fi wake information from macOS ifconfig output', () {
    final info = MacMachineInfoResolver.parseIfconfig('''
en0: flags=8863<UP,BROADCAST,RUNNING>
  ether 02:00:00:00:00:01
  inet 192.168.1.210 netmask 0xffffff00 broadcast 192.168.1.255
''', machineName: 'Test Mac');

    expect(info?.macAddress, '02:00:00:00:00:01');
    expect(info?.broadcastAddress, '192.168.1.255');
    expect(info?.name, 'Test Mac');
  });

  test(
    'parses the latest real Codex quota window without inventing Claude data',
    () {
      final snapshot = LocalUsageReader.parseCodexJsonl('''
{"payload":{"rate_limits":{"primary":{"used_percent":83.0,"window_minutes":10080,"resets_at":1785264136}}}}
''', checkedAt: now);

      expect(snapshot.status, UsageStatus.available);
      expect(snapshot.windows.single.kind, UsageWindowKind.weekly);
      expect(snapshot.windows.single.remainingPercent, 17);
      expect(
        snapshot.windows.single.resetsAt,
        DateTime.fromMillisecondsSinceEpoch(1785264136 * 1000, isUtc: true),
      );
      expect(UnavailableUsageReader().claude.status, UsageStatus.unavailable);
    },
  );

  test('parses a fresh Claude statusline snapshot into real quota windows', () {
    final snapshot = LocalUsageReader.parseClaudeStatusline('''
{"five_hour":{"used_percentage":23.5,"resets_at":1785264136},"seven_day":{"used_percentage":41.2,"resets_at":1785869960},"checkedAt":"2026-07-25T11:59:00Z"}
''', checkedAt: now);

    expect(snapshot.id, 'claude');
    expect(snapshot.status, UsageStatus.available);
    expect(snapshot.windows, hasLength(2));
    final short = snapshot.windows.firstWhere(
      (window) => window.kind == UsageWindowKind.short,
    );
    final weekly = snapshot.windows.firstWhere(
      (window) => window.kind == UsageWindowKind.weekly,
    );
    expect(short.remainingPercent, closeTo(76.5, 0.001));
    expect(
      short.resetsAt,
      DateTime.fromMillisecondsSinceEpoch(1785264136 * 1000, isUtc: true),
    );
    expect(weekly.remainingPercent, closeTo(58.8, 0.001));
  });

  test('uses fresh Claude Desktop percentages and only valid reset hints', () {
    final checkedAt = DateTime.utc(2026, 7, 25, 20, 7);
    final firstUse = checkedAt.subtract(const Duration(hours: 1, minutes: 20));
    final history = jsonEncode({
      'version': 2,
      'samples': [
        {
          't': checkedAt
              .subtract(const Duration(hours: 1, minutes: 25))
              .millisecondsSinceEpoch,
          'org': 'must-not-be-used',
          'u': {'fh': 0, 'sd': 48},
        },
        {
          't': firstUse.millisecondsSinceEpoch,
          'org': 'must-not-be-used',
          'u': {'fh': 21, 'sd': 50},
        },
        {
          't': checkedAt.millisecondsSinceEpoch,
          'org': 'must-not-be-used',
          'u': {'fh': 100, 'sd': 57},
        },
      ],
    });
    final statusline = jsonEncode({
      'five_hour': {
        'used_percentage': 100,
        'resets_at':
            checkedAt
                .subtract(const Duration(hours: 1))
                .millisecondsSinceEpoch ~/
            1000,
      },
      'seven_day': {
        'used_percentage': 48,
        'resets_at':
            checkedAt.add(const Duration(hours: 6)).millisecondsSinceEpoch ~/
            1000,
      },
      'checkedAt': checkedAt
          .subtract(const Duration(hours: 6))
          .toIso8601String(),
    });

    final snapshot = LocalUsageReader.parseClaudeDesktopHistory(
      history,
      checkedAt: checkedAt,
      statuslineText: statusline,
    );

    expect(snapshot.status, UsageStatus.available);
    final short = snapshot.windows.firstWhere(
      (window) => window.kind == UsageWindowKind.short,
    );
    final weekly = snapshot.windows.firstWhere(
      (window) => window.kind == UsageWindowKind.weekly,
    );
    expect(short.remainingPercent, 0);
    expect(short.resetsAt, firstUse.add(const Duration(hours: 5)));
    expect(weekly.remainingPercent, 43);
    expect(weekly.resetsAt, checkedAt.add(const Duration(hours: 6)));
  });

  test('rejects stale Claude Desktop history', () {
    final history = jsonEncode({
      'version': 2,
      'samples': [
        {
          't': now.subtract(const Duration(minutes: 21)).millisecondsSinceEpoch,
          'u': {'fh': 100, 'sd': 57},
        },
      ],
    });

    final snapshot = LocalUsageReader.parseClaudeDesktopHistory(
      history,
      checkedAt: now,
    );

    expect(snapshot.status, UsageStatus.unknown);
    expect(snapshot.windows, isEmpty);
  });

  test('LocalUsageReader prefers fresh Claude Desktop history', () async {
    final directory = Directory.systemTemp.createTempSync();
    addTearDown(() => directory.deleteSync(recursive: true));
    final desktopHistory = File('${directory.path}/plan-usage-history.json')
      ..writeAsStringSync(
        jsonEncode({
          'version': 2,
          'samples': [
            {
              't': now.millisecondsSinceEpoch,
              'org': 'must-not-be-used',
              'u': {'fh': 100, 'sd': 57},
            },
          ],
        }),
      );
    final statusline = File('${directory.path}/claude-usage.json')
      ..writeAsStringSync(
        jsonEncode({
          'five_hour': {
            'used_percentage': 10,
            'resets_at':
                now.add(const Duration(hours: 3)).millisecondsSinceEpoch ~/
                1000,
          },
          'seven_day': {
            'used_percentage': 20,
            'resets_at':
                now.add(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000,
          },
          'checkedAt': now.toIso8601String(),
        }),
      );
    final reader = LocalUsageReader(
      codexSessionsDirectory: directory,
      claudeDesktopHistoryFile: desktopHistory,
      claudeUsageFile: statusline,
      now: () => now,
    );

    final overview = await reader.read();
    final claude = overview.providers.firstWhere(
      (provider) => provider.id == 'claude',
    );

    expect(claude.status, UsageStatus.available);
    expect(
      claude.windows
          .firstWhere((window) => window.kind == UsageWindowKind.short)
          .remainingPercent,
      0,
    );
    expect(
      claude.windows
          .firstWhere((window) => window.kind == UsageWindowKind.weekly)
          .remainingPercent,
      43,
    );
  });

  test(
    'treats a stale Claude statusline snapshot as unmeasured rather than stale data',
    () {
      final snapshot = LocalUsageReader.parseClaudeStatusline('''
{"five_hour":{"used_percentage":10,"resets_at":1785264136},"checkedAt":"2026-07-24T23:00:00Z"}
''', checkedAt: now);

      expect(snapshot.status, UsageStatus.unknown);
      expect(snapshot.windows, isEmpty);
    },
  );

  test(
    'LocalUsageReader falls back to the unavailable Claude message when no statusline file exists',
    () async {
      final reader = LocalUsageReader(
        codexSessionsDirectory: Directory.systemTemp.createTempSync(),
        claudeUsageFile: File(
          '${Directory.systemTemp.createTempSync().path}/missing.json',
        ),
        now: () => now,
      );

      final overview = await reader.read();

      expect(
        overview.providers
            .firstWhere((provider) => provider.id == 'claude')
            .status,
        UsageStatus.unavailable,
      );
    },
  );

  test('writes multiline UTF-8 chat text to the child process', () async {
    const message = '- für morgen\n- für übermorgen';
    final result = await const SystemChatProcessRunner().run(
      '/bin/cat',
      [],
      input: message,
      workingDirectory: Directory.systemTemp.path,
      timeout: const Duration(seconds: 5),
    );
    expect(result.exitCode, 0);
    expect(result.stdout, message);
  });

  group('CliChatExecutor', () {
    test('parses a Claude JSON reply and carries the session id', () async {
      final runner = FakeChatProcessRunner(
        stdout: jsonEncode({
          'result': 'Hallo zurück!',
          'session_id': 'claude-session-1',
          'is_error': false,
        }),
      );
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      final reply = await executor.send(
        tool: ChatTool.claude,
        message: '--version',
      );

      expect(reply.text, 'Hallo zurück!');
      expect(reply.sessionId, 'claude-session-1');
      expect(runner.lastExecutable, '/opt/homebrew/bin/claude');
      expect(runner.lastArguments, [
        '-p',
        '--output-format',
        'json',
        '--tools',
        '',
      ]);
      expect(runner.lastInput, '--version');
    });

    test('resumes an existing Claude session', () async {
      final runner = FakeChatProcessRunner(
        stdout: jsonEncode({
          'result': 'Weiter geht’s.',
          'session_id': 'claude-session-1',
        }),
      );
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      await executor.send(
        tool: ChatTool.claude,
        message: 'Und jetzt?',
        sessionId: 'claude-session-1',
      );

      expect(runner.lastArguments, [
        '-p',
        '--output-format',
        'json',
        '--tools',
        '',
        '--resume=claude-session-1',
      ]);
    });

    test('parses the last Codex agent message from the JSONL stream', () async {
      final runner = FakeChatProcessRunner(
        stdout:
            '${jsonEncode({'type': 'thread.started', 'thread_id': 'codex-thread-1'})}\n'
            '${jsonEncode({
              'type': 'item.completed',
              'item': {'id': 'item_0', 'type': 'error', 'message': 'informational, not fatal'},
            })}\n'
            '${jsonEncode({
              'type': 'item.completed',
              'item': {'id': 'item_1', 'type': 'agent_message', 'text': 'OK'},
            })}\n'
            '${jsonEncode({'type': 'turn.completed'})}\n',
      );
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      final reply = await executor.send(tool: ChatTool.codex, message: '-');

      expect(reply.text, 'OK');
      expect(reply.sessionId, 'codex-thread-1');
      expect(runner.lastArguments, [
        'exec',
        '--json',
        '--skip-git-repo-check',
        '--sandbox',
        'read-only',
        '--',
        '-',
      ]);
      expect(runner.lastInput, '-');
    });

    test('resumes an existing Codex thread without --sandbox', () async {
      final runner = FakeChatProcessRunner(
        stdout:
            '${jsonEncode({'type': 'thread.started', 'thread_id': 'codex-thread-1'})}\n'
            '${jsonEncode({
              'type': 'item.completed',
              'item': {'id': 'item_0', 'type': 'agent_message', 'text': 'OK'},
            })}\n',
      );
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      await executor.send(
        tool: ChatTool.codex,
        message: 'Und jetzt?',
        sessionId: 'codex-thread-1',
      );

      expect(runner.lastArguments, [
        'exec',
        'resume',
        '--json',
        '--skip-git-repo-check',
        '--',
        'codex-thread-1',
        '-',
      ]);
      expect(runner.lastInput, 'Und jetzt?');
    });

    test('throws with the CLI stderr when the process fails', () async {
      final runner = FakeChatProcessRunner(
        stdout: '',
        stderr: 'Fehler: nicht angemeldet\n',
        exitCode: 1,
      );
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      await expectLater(
        executor.send(tool: ChatTool.claude, message: 'Hi'),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            'message',
            'Fehler: nicht angemeldet',
          ),
        ),
      );
    });

    test('throws a friendly error when the process times out', () async {
      final runner = FakeChatProcessRunner(stdout: '', timedOut: true);
      final executor = CliChatExecutor(
        workspaceStore: MemoryWorkspaceStore(
          '/tmp/codex-on-call-test/My Project',
        ),
        processRunner: runner,
      );

      await expectLater(
        executor.send(tool: ChatTool.codex, message: 'Hi'),
        throwsA(isA<ChatException>()),
      );
    });
  });

  group('FileSessionLister', () {
    late Directory claudeDir;
    late Directory codexDir;
    late FileSessionLister lister;

    setUp(() {
      claudeDir = Directory.systemTemp.createTempSync('claude-projects');
      codexDir = Directory.systemTemp.createTempSync('codex-sessions');
      lister = FileSessionLister(
        claudeProjectsDir: claudeDir,
        codexSessionsDir: codexDir,
      );
    });

    tearDown(() {
      claudeDir.deleteSync(recursive: true);
      codexDir.deleteSync(recursive: true);
    });

    test('reads Claude sessions for the matching workspace only', () async {
      final projectDir = Directory('${claudeDir.path}/-Users-test-My-Project')
        ..createSync();
      File('${projectDir.path}/session-a.jsonl').writeAsStringSync(
        '${jsonEncode({
          'type': 'user',
          'cwd': '/tmp/codex-on-call-test/My Project',
          'entrypoint': 'claude-vscode',
          'sessionId': 'session-a',
          'message': {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': 'Baue mir eine Chat-Funktion'},
            ],
          },
        })}\n',
      );
      final otherProjectDir = Directory(
        '${claudeDir.path}/-Users-test-Other-Project',
      )..createSync();
      File('${otherProjectDir.path}/session-b.jsonl').writeAsStringSync(
        '${jsonEncode({
          'type': 'user',
          'cwd': '/tmp/codex-on-call-test/Other Project',
          'entrypoint': 'cli',
          'sessionId': 'session-b',
          'message': {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': 'Nicht relevant'},
            ],
          },
        })}\n',
      );

      final result = await lister.list(
        tool: ChatTool.claude,
        workspace: '/tmp/codex-on-call-test/My Project',
      );

      expect(result, hasLength(1));
      expect(result.single.id, 'session-a');
      expect(result.single.preview, 'Baue mir eine Chat-Funktion');
      expect(result.single.source, 'vscode');
    });

    test('reads Codex sessions from the real rollout schema', () async {
      final dayDir = Directory('${codexDir.path}/2026/07/28')
        ..createSync(recursive: true);
      final file = File('${dayDir.path}/rollout-test.jsonl');
      final lines = [
        jsonEncode({
          'type': 'session_meta',
          'payload': {
            'session_id': 'codex-session-1',
            'cwd': '/tmp/codex-on-call-test/My Project',
            'originator': 'codex_vscode',
          },
        }),
        jsonEncode({
          'type': 'event_msg',
          'payload': {'type': 'user_message', 'message': 'Räum das Repo auf'},
        }),
      ];
      file.writeAsStringSync('${lines.join('\n')}\n');

      final result = await lister.list(
        tool: ChatTool.codex,
        workspace: '/tmp/codex-on-call-test/My Project',
      );

      expect(result, hasLength(1));
      expect(result.single.id, 'codex-session-1');
      expect(result.single.preview, 'Räum das Repo auf');
      expect(result.single.source, 'vscode');
    });
  });

  group('FileWorkspaceStore', () {
    test(
      'persists the workspace across instances and falls back safely',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('workspace-store');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final validDir = Directory('${tempDir.path}/Picked Project')
          ..createSync();
        final storeFile = File('${tempDir.path}/workspace.txt');
        final store = FileWorkspaceStore(
          file: storeFile,
          fallback: tempDir.path,
        );

        expect(await store.read(), tempDir.path);
        await store.write(validDir.path);

        final reloaded = FileWorkspaceStore(
          file: storeFile,
          fallback: tempDir.path,
        );
        expect(await reloaded.read(), validDir.path);
      },
    );

    test('ignores a persisted path that no longer exists', () async {
      final tempDir = Directory.systemTemp.createTempSync('workspace-store');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storeFile = File('${tempDir.path}/workspace.txt')
        ..writeAsStringSync('/no/longer/there');
      final store = FileWorkspaceStore(file: storeFile, fallback: tempDir.path);

      expect(await store.read(), tempDir.path);
    });
  });

  group('FileSystemDirectoryBrowser', () {
    test('lists visible subfolders and the parent path', () async {
      final tempDir = Directory.systemTemp.createTempSync('browse-root');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      Directory('${tempDir.path}/Project A').createSync();
      Directory('${tempDir.path}/Project B').createSync();
      Directory('${tempDir.path}/.hidden').createSync();
      File('${tempDir.path}/README.md').writeAsStringSync('not a folder');

      const browser = FileSystemDirectoryBrowser();
      final listing = await browser.list(tempDir.path);

      expect(listing.entries.map((e) => e.name), ['Project A', 'Project B']);
      expect(listing.parent, isNotNull);
      expect(await browser.exists(tempDir.path), isTrue);
      expect(await browser.exists('${tempDir.path}/missing'), isFalse);
    });

    test('throws for a path that does not exist', () async {
      const browser = FileSystemDirectoryBrowser();
      await expectLater(
        browser.list('/definitely/not/a/real/path'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

class RecordingActionExecutor implements ActionExecutor {
  final List<AgentAction> executed = [];

  @override
  Future<void> execute(AgentAction action) async => executed.add(action);
}

class RecordedCommand {
  const RecordedCommand(this.executable, this.arguments);

  final String executable;
  final List<String> arguments;

  @override
  bool operator ==(Object other) {
    if (other is! RecordedCommand ||
        executable != other.executable ||
        arguments.length != other.arguments.length) {
      return false;
    }
    for (var index = 0; index < arguments.length; index++) {
      if (arguments[index] != other.arguments[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(executable, Object.hashAll(arguments));
}

class RecordingCommandRunner implements CommandRunner {
  RecordingCommandRunner({required this.appAvailability});

  final Map<String, bool> appAvailability;
  final List<RecordedCommand> commands = [];

  @override
  Future<bool> appExists(String applicationName) async {
    return appAvailability[applicationName] ?? false;
  }

  @override
  Future<int> run(String executable, List<String> arguments) async {
    commands.add(RecordedCommand(executable, arguments));
    return 0;
  }
}

class _FixedUsageReader implements UsageReader {
  _FixedUsageReader(this.now);

  final DateTime now;

  @override
  Future<UsageOverview> read() async => UsageOverview(
    checkedAt: now,
    providers: [
      UsageProvider(
        id: 'codex',
        status: UsageStatus.available,
        windows: [
          UsageWindow(
            kind: UsageWindowKind.weekly,
            remainingPercent: 17,
            resetsAt: now.add(const Duration(days: 3)),
          ),
        ],
      ),
      UnavailableUsageReader().claude,
    ],
  );
}

class RecordingChatExecutor implements ChatExecutor {
  ChatReply? nextReply;
  ChatException? error;
  final List<({ChatTool tool, String message, String? sessionId})> calls = [];

  @override
  Future<ChatReply> send({
    required ChatTool tool,
    required String message,
    String? sessionId,
  }) async {
    calls.add((tool: tool, message: message, sessionId: sessionId));
    final error = this.error;
    if (error != null) throw error;
    return nextReply ?? const ChatReply(text: '');
  }
}

class FakeChatProcessRunner implements ChatProcessRunner {
  FakeChatProcessRunner({
    required this.stdout,
    this.stderr = '',
    this.exitCode = 0,
    this.timedOut = false,
  });

  final String stdout;
  final String stderr;
  final int exitCode;
  final bool timedOut;
  String? lastExecutable;
  String? lastInput;
  List<String>? lastArguments;

  @override
  Future<ChatProcessResult> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Duration timeout,
    required String input,
  }) async {
    lastInput = input;
    lastExecutable = executable;
    lastArguments = arguments;
    return ChatProcessResult(
      exitCode: exitCode,
      stdout: stdout,
      stderr: stderr,
      timedOut: timedOut,
    );
  }
}

class RecordingSessionLister implements SessionLister {
  List<ChatSessionSummary> nextResult = const [];
  ChatTool? requestedTool;
  String? requestedWorkspace;

  @override
  Future<List<ChatSessionSummary>> list({
    required ChatTool tool,
    required String workspace,
    int limit = 15,
  }) async {
    requestedTool = tool;
    requestedWorkspace = workspace;
    return nextResult;
  }
}

class FakeDirectoryBrowser implements DirectoryBrowser {
  final Set<String> existingPaths = {
    '/tmp/codex-on-call-test/My Project',
    '/tmp/codex-on-call-test/Other Project',
  };
  final Map<String, DirectoryListing> listings = {};

  @override
  Future<bool> exists(String path) async => existingPaths.contains(path);

  @override
  Future<DirectoryListing> list(String path) async {
    final listing = listings[path];
    if (listing == null) {
      throw const FormatException('Ordner nicht gefunden.');
    }
    return listing;
  }
}
