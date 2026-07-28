import 'dart:io';

import 'models.dart';

class MacMachineInfoResolver {
  const MacMachineInfoResolver();

  Future<MachineInfo> resolve() async {
    for (final interface in ['en0', 'en1']) {
      final result = await Process.run('/sbin/ifconfig', [interface]);
      if (result.exitCode != 0) continue;
      final parsed = parseIfconfig(
        result.stdout as String,
        machineName: Platform.localHostname,
      );
      if (parsed != null) return parsed;
    }
    throw StateError('Keine aktive WLAN-Schnittstelle gefunden.');
  }

  static MachineInfo? parseIfconfig(
    String output, {
    required String machineName,
  }) {
    final mac = RegExp(
      r'\bether\s+([0-9a-f]{2}(?::[0-9a-f]{2}){5})',
      caseSensitive: false,
    ).firstMatch(output)?.group(1);
    final network = RegExp(
      r'\binet\s+(\d{1,3}(?:\.\d{1,3}){3}).*?\bbroadcast\s+'
      r'(\d{1,3}(?:\.\d{1,3}){3})',
    ).firstMatch(output);
    if (mac == null || network == null) return null;
    return MachineInfo(
      name: machineName,
      macAddress: mac.toLowerCase(),
      broadcastAddress: network.group(2)!,
    );
  }

  Future<String> localAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (_isPrivateIpv4(address.address)) return address.address;
      }
    }
    throw StateError('Keine lokale IPv4-Adresse gefunden.');
  }

  static bool _isPrivateIpv4(String value) {
    final parts = value.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((part) => part == null)) return false;
    final first = parts[0]!;
    final second = parts[1]!;
    return first == 10 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }
}
