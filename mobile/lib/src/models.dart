enum RemoteAction {
  wake,
  codex,
  claude,
  all;

  String get successMessage => switch (this) {
    RemoteAction.wake => 'Der Mac wurde aufgeweckt.',
    RemoteAction.codex => 'Codex wurde gestartet.',
    RemoteAction.claude => 'Claude wurde gestartet.',
    RemoteAction.all => 'Codex und Claude wurden gestartet.',
  };
}

enum ChatTool {
  claude,
  codex;

  String get label => switch (this) {
    ChatTool.claude => 'Claude',
    ChatTool.codex => 'Codex',
  };
}

class ChatReply {
  const ChatReply({required this.text, required this.isError});

  final String text;
  final bool isError;
}

class ChatSessionSummary {
  const ChatSessionSummary({
    required this.id,
    required this.preview,
    required this.updatedAt,
    required this.source,
  });

  factory ChatSessionSummary.fromJson(Map<String, dynamic> json) {
    return ChatSessionSummary(
      id: json['id'] as String? ?? '',
      preview: json['preview'] as String? ?? '',
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      source: json['source'] as String? ?? 'unknown',
    );
  }

  final String id;
  final String preview;
  final DateTime updatedAt;
  final String source;

  String get sourceLabel => switch (source) {
    'vscode' => 'VS Code',
    'desktop' => 'Desktop-App',
    'cli' => 'Terminal',
    _ => 'Unbekannt',
  };
}

class DirectoryEntry {
  const DirectoryEntry({required this.name, required this.path});

  factory DirectoryEntry.fromJson(Map<String, dynamic> json) {
    return DirectoryEntry(
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
    );
  }

  final String name;
  final String path;
}

class DirectoryListing {
  const DirectoryListing({
    required this.path,
    required this.parent,
    required this.entries,
  });

  factory DirectoryListing.fromJson(Map<String, dynamic> json) {
    return DirectoryListing(
      path: json['path'] as String? ?? '',
      parent: json['parent'] as String?,
      entries: (json['entries'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (value) => DirectoryEntry.fromJson(value.cast<String, dynamic>()),
          )
          .toList(),
    );
  }

  final String path;
  final String? parent;
  final List<DirectoryEntry> entries;
}

enum ConnectionMode { automatic, tailscale, local }

class ConnectionConfig {
  const ConnectionConfig({
    required this.endpoint,
    required this.deviceSecretBase64,
    required this.macAddress,
    required this.broadcastAddress,
    this.remoteEndpoint,
    this.machineName = 'MacBook',
    this.connectionMode = ConnectionMode.automatic,
  });

  final String endpoint;
  final String? remoteEndpoint;
  final String deviceSecretBase64;
  final String macAddress;
  final String broadcastAddress;
  final String machineName;
  final ConnectionMode connectionMode;

  ConnectionConfig withRemoteEndpoint(
    String? value, {
    ConnectionMode? connectionMode,
  }) {
    return ConnectionConfig(
      endpoint: endpoint,
      remoteEndpoint: value,
      deviceSecretBase64: deviceSecretBase64,
      macAddress: macAddress,
      broadcastAddress: broadcastAddress,
      machineName: machineName,
      connectionMode: connectionMode ?? this.connectionMode,
    );
  }

  ConnectionConfig withConnectionMode(ConnectionMode value) {
    return ConnectionConfig(
      endpoint: endpoint,
      remoteEndpoint: remoteEndpoint,
      deviceSecretBase64: deviceSecretBase64,
      macAddress: macAddress,
      broadcastAddress: broadcastAddress,
      machineName: machineName,
      connectionMode: value,
    );
  }
}

enum UsageAvailability { available, unavailable, unknown }

enum UsageWindowKind { short, weekly, unknown }

class UsageWindow {
  const UsageWindow({
    required this.kind,
    required this.remainingPercent,
    this.resetsAt,
  });

  factory UsageWindow.fromJson(Map<String, dynamic> json) {
    final kindName = json['kind'] as String? ?? 'unknown';
    return UsageWindow(
      kind: UsageWindowKind.values.firstWhere(
        (value) => value.name == kindName,
        orElse: () => UsageWindowKind.unknown,
      ),
      remainingPercent: (json['remainingPercent'] as num?)?.toDouble() ?? 0,
      resetsAt: DateTime.tryParse(json['resetsAt'] as String? ?? '')?.toLocal(),
    );
  }

  final UsageWindowKind kind;
  final double remainingPercent;
  final DateTime? resetsAt;

  double get usedPercent => 100 - remainingPercent;
}

class UsageProvider {
  const UsageProvider({
    required this.id,
    required this.status,
    this.remainingPercent,
    this.resetsAt,
    this.message,
    this.windows = const [],
  });

  factory UsageProvider.fromJson(Map<String, dynamic> json) {
    final windows = (json['windows'] as List? ?? const [])
        .whereType<Map>()
        .map((value) => UsageWindow.fromJson(value.cast<String, dynamic>()))
        .toList();
    UsageWindow? constrained;
    for (final window in windows) {
      if (constrained == null ||
          window.remainingPercent < constrained.remainingPercent) {
        constrained = window;
      }
    }
    final statusName = json['status'] as String? ?? 'unknown';
    return UsageProvider(
      id: json['id'] as String? ?? 'unknown',
      status: UsageAvailability.values.firstWhere(
        (value) => value.name == statusName,
        orElse: () => UsageAvailability.unknown,
      ),
      remainingPercent:
          (json['remainingPercent'] as num?)?.toDouble() ??
          constrained?.remainingPercent,
      resetsAt: constrained?.resetsAt,
      message: json['message'] as String?,
      windows: windows,
    );
  }

  final String id;
  final UsageAvailability status;
  final double? remainingPercent;
  final DateTime? resetsAt;

  final String? message;
  final List<UsageWindow> windows;
  bool get exhausted => remainingPercent != null && remainingPercent! <= 0;
}

class UsageOverview {
  const UsageOverview({required this.checkedAt, required this.providers});

  factory UsageOverview.fromJson(Map<String, dynamic> json) {
    return UsageOverview(
      checkedAt:
          DateTime.tryParse(json['checkedAt'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      providers: (json['providers'] as List? ?? const [])
          .whereType<Map>()
          .map((value) => UsageProvider.fromJson(value.cast<String, dynamic>()))
          .toList(),
    );
  }

  final DateTime checkedAt;
  final List<UsageProvider> providers;

  UsageProvider? provider(String id) {
    for (final provider in providers) {
      if (provider.id == id) return provider;
    }
    return null;
  }
}
