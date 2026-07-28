import 'dart:convert';

enum AgentAction {
  wake,
  codex,
  claude,
  all;

  static AgentAction? fromPath(String value) {
    for (final action in values) {
      if (action.name == value) return action;
    }
    return null;
  }
}

enum ChatTool {
  claude,
  codex;

  static ChatTool? fromPath(String value) {
    for (final tool in values) {
      if (tool.name == value) return tool;
    }
    return null;
  }
}

class PairedDevice {
  const PairedDevice({required this.deviceName, required this.secret});

  factory PairedDevice.fromJson(Map<String, Object?> json) {
    final name = json['deviceName'];
    final secret = json['secret'];
    if (name is! String || secret is! String) {
      throw const FormatException('Ungültige Gerätekonfiguration.');
    }
    final secretBytes = base64Decode(secret);
    if (secretBytes.length != 32) {
      throw const FormatException('Ungültiger Geräteschlüssel.');
    }
    return PairedDevice(deviceName: name, secret: secretBytes);
  }

  final String deviceName;
  final List<int> secret;

  Map<String, String> toJson() => {
    'deviceName': deviceName,
    'secret': base64Encode(secret),
  };
}

class MachineInfo {
  const MachineInfo({
    required this.name,
    required this.macAddress,
    required this.broadcastAddress,
  });

  final String name;
  final String macAddress;
  final String broadcastAddress;
}
