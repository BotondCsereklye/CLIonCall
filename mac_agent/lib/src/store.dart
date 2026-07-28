import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'models.dart';

abstract interface class DeviceStore {
  Future<PairedDevice?> read();
  Future<void> write(PairedDevice device);
}

class MemoryDeviceStore implements DeviceStore {
  MemoryDeviceStore([this.value]);

  PairedDevice? value;

  @override
  Future<PairedDevice?> read() async => value;

  @override
  Future<void> write(PairedDevice device) async => value = device;
}

class FileDeviceStore implements DeviceStore {
  FileDeviceStore(this.file);

  final File file;

  @override
  Future<PairedDevice?> read() async {
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Ungültige Gerätekonfiguration.');
    }
    return PairedDevice.fromJson(decoded);
  }

  @override
  Future<void> write(PairedDevice device) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(device.toJson()), flush: true);
    await Process.run('/bin/chmod', ['600', temporary.path]);
    await temporary.rename(file.path);
  }

  static File defaultFile(Map<String, String> environment) {
    final userHome = environment['HOME'];
    if (userHome == null || userHome.isEmpty) {
      throw StateError('HOME ist nicht gesetzt.');
    }
    return File(
      path.join(
        userHome,
        'Library',
        'Application Support',
        'CodexOnCall',
        'paired-device.json',
      ),
    );
  }
}
