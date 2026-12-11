import 'package:codex_on_call/src/controller.dart';
import 'package:codex_on_call/src/models.dart';
import 'package:codex_on_call/src/notifications.dart';
import 'package:codex_on_call/src/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart';

void main() {
  test('pair normalizes the address and persists the connection', () async {
    final store = MemoryConnectionStore();
    final gateway = FakeRemoteGateway();
    final controller = OnCallController(store: store, gateway: gateway);
    await controller.initialize();

    await controller.pair(address: '192.168.1.210', code: '482913');

    expect(controller.isPaired, isTrue);
    expect(store.value?.endpoint, 'http://192.168.1.210:41234');
  });

  test('pair rejects an invalid code before making a network call', () async {
    final controller = OnCallController(
      store: MemoryConnectionStore(),
      gateway: FakeRemoteGateway(),
    );
    await controller.initialize();

    await expectLater(
      controller.pair(address: '192.168.1.210', code: '12'),
      throwsA(isA<FormatException>()),
    );
  });

  test('adds remote access with automatic local Wi-Fi fallback', () async {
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
    await controller.initialize();

    await controller.configureRemoteAccess('https://test-mac.example.ts.net/');

    expect(
      controller.connection?.remoteEndpoint,
      'https://test-mac.example.ts.net',
    );
    expect(store.value?.remoteEndpoint, 'https://test-mac.example.ts.net');
    expect(store.value?.connectionMode, ConnectionMode.automatic);
  });

  test('persists an explicit local or Tailscale connection mode', () async {
    final store = MemoryConnectionStore(
      const ConnectionConfig(
        endpoint: 'http://192.168.1.210:41234',
        remoteEndpoint: 'https://test-mac.example.ts.net',
        deviceSecretBase64: 'c2VjcmV0',
        macAddress: 'aa:bb:cc:dd:ee:ff',
        broadcastAddress: '192.168.1.255',
      ),
    );
    final controller = OnCallController(
      store: store,
      gateway: FakeRemoteGateway(),
    );
    await controller.initialize();

    await controller.setConnectionMode(ConnectionMode.local);
    expect(store.value?.connectionMode, ConnectionMode.local);

    await controller.setConnectionMode(ConnectionMode.tailscale);
    expect(store.value?.connectionMode, ConnectionMode.tailscale);
  });

  test(
    'rejects Tailscale mode until a Tailscale address is configured',
    () async {
      final controller = OnCallController(
        store: MemoryConnectionStore(
          const ConnectionConfig(
            endpoint: 'http://192.168.1.210:41234',
            deviceSecretBase64: 'c2VjcmV0',
            macAddress: 'aa:bb:cc:dd:ee:ff',
            broadcastAddress: '192.168.1.255',
          ),
        ),
        gateway: FakeRemoteGateway(),
      );
      await controller.initialize();

      await expectLater(
        controller.setConnectionMode(ConnectionMode.tailscale),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('rejects an insecure remote endpoint', () async {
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
    await controller.initialize();

    await expectLater(
      controller.configureRemoteAccess('http://public.example.com:41234'),
      throwsA(isA<FormatException>()),
    );

    expect(store.value?.remoteEndpoint, isNull);
  });

  test(
    'disables the remote endpoint without losing the local pairing',
    () async {
      final store = MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          remoteEndpoint: 'https://test-mac.example.ts.net',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      );
      final controller = OnCallController(
        store: store,
        gateway: FakeRemoteGateway(),
      );
      await controller.initialize();

      await controller.disableRemoteAccess();

      expect(controller.isPaired, isTrue);
      expect(store.value?.remoteEndpoint, isNull);
      expect(store.value?.endpoint, 'http://192.168.1.210:41234');
    },
  );

  test('disconnect clears the securely stored pairing', () async {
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
    await controller.initialize();

    await controller.disconnect();

    expect(controller.isPaired, isFalse);
    expect(store.value, isNull);
  });

  test('refreshes quota data and schedules reset notifications', () async {
    final gateway = FakeRemoteGateway();
    final notifications = _RecordingUsageNotifications();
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
      usageNotifications: notifications,
    );

    await controller.initialize();

    expect(controller.usage?.provider('codex')?.remainingPercent, 17);
    expect(notifications.scheduled, ['codex']);
  });

  test('starts a persistent five-hour Claude limit timer', () async {
    final timerStore = _MemoryClaudeTimerStore();
    final controller = OnCallController(
      store: MemoryConnectionStore(),
      gateway: FakeRemoteGateway(),
      claudeTimerStore: timerStore,
    );
    await controller.initialize();

    await controller.startClaudeLimitTimer();

    expect(controller.usage?.provider('claude')?.exhausted, isTrue);
    expect(timerStore.value, isNotNull);
  });

  test('keeps the Claude timer visible after refreshing usage', () async {
    final timerStore = _MemoryClaudeTimerStore()
      ..value = DateTime.now().add(const Duration(hours: 4));
    final controller = OnCallController(
      store: MemoryConnectionStore(
        const ConnectionConfig(
          endpoint: 'http://192.168.1.210:41234',
          deviceSecretBase64: 'c2VjcmV0',
          macAddress: 'aa:bb:cc:dd:ee:ff',
          broadcastAddress: '192.168.1.255',
        ),
      ),
      gateway: FakeRemoteGateway(),
      claudeTimerStore: timerStore,
    );

    await controller.initialize();
    await controller.refreshUsage();

    expect(controller.usage?.provider('claude')?.exhausted, isTrue);
    expect(controller.usage?.provider('claude')?.resetsAt, timerStore.value);
  });

  test('real Claude quota replaces and clears the manual timer', () async {
    final timerStore = _MemoryClaudeTimerStore()
      ..value = DateTime.now().add(const Duration(hours: 4));
    final gateway = FakeRemoteGateway()
      ..usage = UsageOverview(
        checkedAt: DateTime.now(),
        providers: [
          UsageProvider(
            id: 'claude',
            status: UsageAvailability.available,
            remainingPercent: 36,
            resetsAt: DateTime.now().add(const Duration(hours: 1, minutes: 20)),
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
      claudeTimerStore: timerStore,
    );

    await controller.initialize();

    expect(controller.usage?.provider('claude')?.remainingPercent, 36);
    expect(timerStore.value, isNull);
  });
}

class _RecordingUsageNotifications implements UsageNotifications {
  final List<String> scheduled = [];

  @override
  Future<void> sync(UsageOverview overview) async {
    scheduled.addAll(
      overview.providers
          .where((provider) => provider.resetsAt != null)
          .map((provider) => provider.id),
    );
  }
}

class _MemoryClaudeTimerStore implements ClaudeTimerStore {
  DateTime? value;

  @override
  Future<DateTime?> readResetAt() async => value;

  @override
  Future<void> writeResetAt(DateTime? value) async => this.value = value;
}
