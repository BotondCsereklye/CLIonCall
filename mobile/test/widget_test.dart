import 'package:codex_on_call/app.dart';
import 'package:codex_on_call/src/controller.dart';
import 'package:codex_on_call/src/models.dart';
import 'package:codex_on_call/src/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The home screen has grown taller than the default 800x600 test surface,
/// so far-down content (like the primary action button) never gets built by
/// the lazy sliver list. Widening the surface avoids relying on scrolling.
void _useTallViewport(WidgetTester tester) {
  addTearDown(tester.view.reset);
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
}

void main() {
  testWidgets('shows a simple pairing screen for a new phone', (tester) async {
    final controller = OnCallController(
      store: MemoryConnectionStore(),
      gateway: FakeRemoteGateway(),
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Mit deinem Mac verbinden'), findsOneWidget);
    expect(find.byKey(const Key('mac-address-field')), findsOneWidget);
    expect(find.byKey(const Key('pairing-code-field')), findsOneWidget);
    expect(find.text('Verbinden'), findsOneWidget);
  });

  testWidgets('the primary button wakes the Mac and opens both tools', (
    tester,
  ) async {
    _useTallViewport(tester);
    final gateway = FakeRemoteGateway();
    final controller = OnCallController(
      store: MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      ),
      gateway: gateway,
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.text('17 % übrig'), findsOneWidget);
    expect(find.text('Claude'), findsWidgets);
    await tester.ensureVisible(find.text('Alles starten'));
    await tester.tap(find.text('Alles starten'));
    await tester.pumpAndSettle();

    expect(gateway.actions, [RemoteAction.all]);
    await tester.ensureVisible(find.text('Codex und Claude wurden gestartet.'));
    expect(find.text('Codex und Claude wurden gestartet.'), findsOneWidget);
  });

  testWidgets('shows Claude short and weekly usage with percentages', (
    tester,
  ) async {
    _useTallViewport(tester);
    final gateway = FakeRemoteGateway()
      ..usage = UsageOverview(
        checkedAt: DateTime.now(),
        providers: [
          UsageProvider(
            id: 'claude',
            status: UsageAvailability.available,
            remainingPercent: 24,
            resetsAt: DateTime.now().add(const Duration(hours: 1, minutes: 20)),
            windows: [
              UsageWindow(
                kind: UsageWindowKind.short,
                remainingPercent: 24,
                resetsAt: DateTime.now().add(
                  const Duration(hours: 1, minutes: 20),
                ),
              ),
              UsageWindow(
                kind: UsageWindowKind.weekly,
                remainingPercent: 68,
                resetsAt: DateTime.now().add(const Duration(days: 4)),
              ),
            ],
          ),
        ],
      );
    final controller = OnCallController(
      store: MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      ),
      gateway: gateway,
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('5 Stunden'), findsOneWidget);
    expect(find.text('76 % genutzt · 24 % übrig'), findsOneWidget);
    expect(find.text('7 Tage'), findsOneWidget);
    expect(find.text('32 % genutzt · 68 % übrig'), findsOneWidget);
  });

  testWidgets('shows when secure access from other Wi-Fi networks is ready', (
    tester,
  ) async {
    _useTallViewport(tester);
    final controller = OnCallController(
      store: MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          remoteEndpoint: 'https://test-mac.example.ts.net',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      ),
      gateway: FakeRemoteGateway(),
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Überall erreichbar'), findsOneWidget);
    expect(find.byKey(const Key('remote-access-button')), findsOneWidget);
    expect(find.byKey(const Key('connection-mode-selector')), findsOneWidget);
  });

  testWidgets('lets the user select local transport', (tester) async {
    _useTallViewport(tester);
    final store = MemoryConnectionStore(
      const ConnectionConfig(
        endpoint: 'http://192.168.1.210:41234',
        remoteEndpoint: 'https://test-mac.example.ts.net',
        connectionMode: ConnectionMode.tailscale,
        deviceSecretBase64: 'c2VjcmV0',
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '192.168.1.255',
      ),
    );
    final controller = OnCallController(
      store: store,
      gateway: FakeRemoteGateway(),
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('connection-mode-local')));
    await tester.pumpAndSettle();

    expect(store.value?.connectionMode, ConnectionMode.local);
  });

  testWidgets('configures remote access from the Mac card', (tester) async {
    _useTallViewport(tester);
    final store = MemoryConnectionStore(
      const ConnectionConfig(
        endpoint: 'http://192.168.1.210:41234',
        deviceSecretBase64: 'c2VjcmV0',
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '192.168.1.255',
      ),
    );
    final controller = OnCallController(
      store: store,
      gateway: FakeRemoteGateway(),
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('remote-access-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('remote-address-field')),
      'https://test-mac.example.ts.net',
    );
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    expect(find.text('Überall erreichbar'), findsOneWidget);
    expect(store.value?.remoteEndpoint, 'https://test-mac.example.ts.net');
  });

  testWidgets('chats directly with Claude from the home screen', (
    tester,
  ) async {
    _useTallViewport(tester);
    final gateway = FakeRemoteGateway();
    final controller = OnCallController(
      store: MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      ),
      gateway: gateway,
    );

    await tester.pumpWidget(CodexOnCallApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('claude-chat-button')));
    await tester.pumpAndSettle();

    expect(find.text('Chat mit Claude'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('chat-input-field')),
      'Hallo Claude',
    );
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pumpAndSettle();

    expect(gateway.chatMessages.single.tool, ChatTool.claude);
    expect(gateway.chatMessages.single.message, 'Hallo Claude');
    expect(find.text('Hallo Claude'), findsOneWidget);
    expect(find.text('Antwort auf: Hallo Claude'), findsOneWidget);
  });
}

class FakeRemoteGateway implements RemoteGateway {
  final List<RemoteAction> actions = [];
  final List<
    ({ChatTool tool, String message, bool reset, String? resumeSessionId})
  >
  chatMessages = [];
  ChatReply Function(ChatTool tool, String message, bool reset)?
  chatReplyBuilder;
  String workspace = '/tmp/codex-on-call-test/My Project';
  final Map<String, DirectoryListing> listings = {};
  List<ChatSessionSummary> sessions = [];
  UsageOverview usage = UsageOverview(
    checkedAt: DateTime.utc(2026, 7, 25),
    providers: [
      UsageProvider(
        id: 'codex',
        status: UsageAvailability.available,
        remainingPercent: 17,
        resetsAt: DateTime.utc(2026, 7, 28),
      ),
      const UsageProvider(id: 'claude', status: UsageAvailability.unavailable),
    ],
  );

  @override
  Future<ConnectionConfig> pair({
    required String endpoint,
    required String code,
    required String deviceName,
  }) async {
    return ConnectionConfig(
      endpoint: endpoint,
      deviceSecretBase64: 'c2VjcmV0',
      macAddress: 'aa:bb:cc:dd:ee:ff',
      broadcastAddress: '192.168.1.255',
    );
  }

  @override
  Future<void> runAction(ConnectionConfig config, RemoteAction action) async {
    actions.add(action);
  }

  @override
  Future<UsageOverview> fetchUsage(ConnectionConfig config) async => usage;

  @override
  Future<ChatReply> sendChatMessage(
    ConnectionConfig config,
    ChatTool tool,
    String message, {
    bool reset = false,
    String? resumeSessionId,
  }) async {
    chatMessages.add((
      tool: tool,
      message: message,
      reset: reset,
      resumeSessionId: resumeSessionId,
    ));
    final builder = chatReplyBuilder;
    if (builder != null) return builder(tool, message, reset);
    if (reset || resumeSessionId != null) {
      return const ChatReply(text: '', isError: false);
    }
    return ChatReply(text: 'Antwort auf: $message', isError: false);
  }

  @override
  Future<List<ChatSessionSummary>> fetchChatSessions(
    ConnectionConfig config,
    ChatTool tool,
  ) async => sessions;

  @override
  Future<String> getWorkspace(ConnectionConfig config) async => workspace;

  @override
  Future<String> setWorkspace(ConnectionConfig config, String path) async {
    workspace = path;
    return path;
  }

  @override
  Future<DirectoryListing> browse(
    ConnectionConfig config, {
    String? path,
  }) async {
    final resolved = path ?? workspace;
    return listings[resolved] ??
        DirectoryListing(path: resolved, parent: null, entries: const []);
  }
}

class MemoryConnectionStore implements ConnectionStore {
  MemoryConnectionStore([this.value]);

  ConnectionConfig? value;

  @override
  Future<void> clear() async => value = null;

  @override
  Future<ConnectionConfig?> read() async => value;

  @override
  Future<void> write(ConnectionConfig config) async => value = config;
}
