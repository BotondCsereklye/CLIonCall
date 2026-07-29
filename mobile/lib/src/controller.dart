import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'services.dart';
import 'notifications.dart';

class OnCallController extends ChangeNotifier {
  OnCallController({
    required this.store,
    required this.gateway,
    UsageNotifications? usageNotifications,
    ClaudeTimerStore? claudeTimerStore,
  }) : usageNotifications =
           usageNotifications ?? const NoopUsageNotifications(),
       claudeTimerStore = claudeTimerStore ?? const NoopClaudeTimerStore();

  final ConnectionStore store;
  final RemoteGateway gateway;
  final UsageNotifications usageNotifications;
  final ClaudeTimerStore claudeTimerStore;
  ConnectionConfig? _connection;
  bool _initialized = false;
  bool _busy = false;
  String? _message;
  String? _error;
  UsageOverview? _usage;
  String? _workspace;

  bool get isPaired => _connection != null;
  bool get isBusy => _busy;
  String? get message => _message;
  String? get error => _error;
  ConnectionConfig? get connection => _connection;
  UsageOverview? get usage => _usage;
  String? get workspace => _workspace;
  String get workspaceLabel {
    final parts =
        _workspace?.split('/').where((part) => part.isNotEmpty).toList() ??
        const [];
    return parts.isEmpty ? 'Ordner wählen' : parts.last;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _connection = await store.read();
    _initialized = true;
    if (_connection != null) {
      await refreshUsage(silent: true);
      await refreshWorkspace();
    }
    notifyListeners();
  }

  Future<void> refreshWorkspace() async {
    final connection = _connection;
    if (connection == null) return;
    try {
      _workspace = await gateway.getWorkspace(connection);
      notifyListeners();
    } catch (_) {
      // The Mac may be unreachable right now; keep showing the last-known
      // folder and let the picker screen surface a fresh error if opened.
    }
  }

  Future<void> refreshUsage({bool silent = false}) async {
    final connection = _connection;
    if (connection == null) return;
    try {
      _usage = await gateway.fetchUsage(connection);
      final claudeReset = await claudeTimerStore.readResetAt();
      final measuredClaude = _usage?.provider('claude');
      final hasMeasuredClaude =
          measuredClaude?.status == UsageAvailability.available &&
          measuredClaude?.remainingPercent != null;
      if (hasMeasuredClaude) {
        if (claudeReset != null) {
          await claudeTimerStore.writeResetAt(null);
        }
      } else if (claudeReset != null && claudeReset.isAfter(DateTime.now())) {
        _applyClaudeTimer(claudeReset);
      } else if (claudeReset != null) {
        await claudeTimerStore.writeResetAt(null);
      }
      await usageNotifications.sync(_usage!);
      if (!silent) _message = 'Kontingente aktualisiert.';
    } catch (_) {
      if (!silent) _error = 'Kontingente konnten nicht geladen werden.';
    }
    notifyListeners();
  }

  Future<void> startClaudeLimitTimer() async {
    final resetAt = DateTime.now().add(const Duration(hours: 5));
    await claudeTimerStore.writeResetAt(resetAt);
    _applyClaudeTimer(resetAt);
    await usageNotifications.sync(_usage!);
    _message = 'Claude-Timer für 5 Stunden gestartet.';
    notifyListeners();
  }

  void _applyClaudeTimer(DateTime resetAt) {
    final current = _usage;
    final providers = [
      ...?current?.providers.where((provider) => provider.id != 'claude'),
      UsageProvider(
        id: 'claude',
        status: UsageAvailability.available,
        remainingPercent: 0,
        resetsAt: resetAt,
        message: 'Manueller 5-Stunden-Timer',
      ),
    ];
    _usage = UsageOverview(
      checkedAt: current?.checkedAt ?? DateTime.now(),
      providers: providers,
    );
  }

  Future<void> pair({required String address, required String code}) async {
    final endpoint = _normalizeEndpoint(address);
    if (!RegExp(r'^\d{6}$').hasMatch(code.trim())) {
      throw const FormatException('Der Code muss aus 6 Ziffern bestehen.');
    }
    await _perform(() async {
      final connection = await gateway.pair(
        endpoint: endpoint,
        code: code.trim(),
        deviceName: Platform.operatingSystem == 'ios'
            ? 'iPhone'
            : 'Android-Handy',
      );
      await store.write(connection);
      _connection = connection;
      _message = 'Sicher mit ${connection.machineName} verbunden.';
    });
  }

  Future<void> runAction(RemoteAction action) async {
    final connection = _connection;
    if (connection == null) {
      throw StateError('Nicht verbunden.');
    }
    await _perform(() async {
      await gateway.runAction(connection, action);
      _message = action.successMessage;
    });
  }

  Future<void> configureRemoteAccess(String address) async {
    final connection = _connection;
    if (connection == null) {
      throw StateError('Nicht verbunden.');
    }
    final endpoint = _normalizeRemoteEndpoint(address);
    await _perform(() async {
      final updated = connection.withRemoteEndpoint(
        endpoint,
        connectionMode: ConnectionMode.automatic,
      );
      await store.write(updated);
      _connection = updated;
      _message =
          'Tailscale ist eingerichtet. Das lokale WLAN bleibt als Rückfall aktiv.';
    });
  }

  Future<void> disableRemoteAccess() async {
    final connection = _connection;
    if (connection == null) return;
    await _perform(() async {
      final updated = connection.withRemoteEndpoint(
        null,
        connectionMode: ConnectionMode.local,
      );
      await store.write(updated);
      _connection = updated;
      _message = 'Fernzugriff wurde deaktiviert.';
    });
  }

  Future<void> setConnectionMode(ConnectionMode mode) async {
    final connection = _connection;
    if (connection == null) {
      throw StateError('Nicht verbunden.');
    }
    if (mode == ConnectionMode.tailscale &&
        (connection.remoteEndpoint == null ||
            connection.remoteEndpoint!.isEmpty)) {
      throw const FormatException('Richte zuerst eine Tailscale-Adresse ein.');
    }
    await _perform(() async {
      final updated = connection.withConnectionMode(mode);
      await store.write(updated);
      _connection = updated;
      _message = switch (mode) {
        ConnectionMode.automatic => 'Automatische Verbindung ausgewählt.',
        ConnectionMode.tailscale => 'Tailscale-Verbindung ausgewählt.',
        ConnectionMode.local => 'Lokale Verbindung ausgewählt.',
      };
    });
  }

  Future<void> disconnect() async {
    await store.clear();
    _connection = null;
    _usage = null;
    _message = null;
    _error = null;
    notifyListeners();
  }

  Future<void> _perform(Future<void> Function() operation) async {
    _busy = true;
    _error = null;
    _message = null;
    notifyListeners();
    try {
      await operation();
    } catch (error) {
      _error = switch (error) {
        RemoteException() => error.message,
        FormatException() => error.message,
        _ => 'Etwas ist schiefgelaufen.',
      };
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  static String _normalizeEndpoint(String value) {
    var normalized = value.trim();
    if (normalized.isEmpty) {
      throw const FormatException('Bitte gib die Mac-Adresse ein.');
    }
    if (!normalized.startsWith('http://') &&
        !normalized.startsWith('https://')) {
      normalized = 'http://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('Ungültige Mac-Adresse.');
    }
    final port = uri.hasPort ? uri.port : 41234;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: port,
    ).toString().replaceAll(RegExp(r'/$'), '');
  }

  static String _normalizeRemoteEndpoint(String value) {
    final normalized = value.trim();
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException(
        'Der Fernzugriff braucht eine gültige HTTPS-Adresse.',
      );
    }
    return Uri(
      scheme: 'https',
      host: uri.host,
      port: uri.hasPort && uri.port != 443 ? uri.port : null,
    ).toString().replaceAll(RegExp(r'/$'), '');
  }
}
