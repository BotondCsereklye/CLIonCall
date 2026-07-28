import 'dart:io';

import 'package:path/path.dart' as p;

abstract interface class WorkspaceStore {
  Future<String> read();
  Future<void> write(String path);
}

/// Persists the currently selected project folder to disk so it survives
/// helper restarts. Falls back to [fallback] (the `--workspace` startup
/// argument) until the phone picks a folder for the first time.
class FileWorkspaceStore implements WorkspaceStore {
  FileWorkspaceStore({required this.file, required this.fallback});

  final File file;
  final String fallback;
  String? _cached;

  @override
  Future<String> read() async {
    final cached = _cached;
    if (cached != null) return cached;
    if (await file.exists()) {
      final stored = (await file.readAsString()).trim();
      if (stored.isNotEmpty && await Directory(stored).exists()) {
        _cached = stored;
        return stored;
      }
    }
    _cached = fallback;
    return fallback;
  }

  @override
  Future<void> write(String path) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(path);
    _cached = path;
  }
}

class MemoryWorkspaceStore implements WorkspaceStore {
  MemoryWorkspaceStore(this._current);

  String _current;

  @override
  Future<String> read() async => _current;

  @override
  Future<void> write(String path) async => _current = path;
}

class DirectoryEntry {
  const DirectoryEntry({required this.name, required this.path});

  final String name;
  final String path;

  Map<String, Object?> toJson() => {'name': name, 'path': path};
}

class DirectoryListing {
  const DirectoryListing({
    required this.path,
    required this.parent,
    required this.entries,
  });

  final String path;
  final String? parent;
  final List<DirectoryEntry> entries;

  Map<String, Object?> toJson() => {
    'path': path,
    'parent': parent,
    'entries': [for (final entry in entries) entry.toJson()],
  };
}

abstract interface class DirectoryBrowser {
  Future<DirectoryListing> list(String path);
  Future<bool> exists(String path);
}

/// Lists the subfolders of a directory so the phone can pick a project
/// folder without a Mac-side file dialog. Only visible (non dot-prefixed)
/// directories are listed; files are omitted since only a folder is picked.
class FileSystemDirectoryBrowser implements DirectoryBrowser {
  const FileSystemDirectoryBrowser();

  @override
  Future<bool> exists(String path) => Directory(path).exists();

  @override
  Future<DirectoryListing> list(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) {
      throw const FormatException('Ordner nicht gefunden.');
    }
    final resolved = p.normalize(dir.absolute.path);
    final entries = <DirectoryEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      entries.add(DirectoryEntry(name: name, path: p.normalize(entity.path)));
    }
    entries.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    final parent = p.dirname(resolved);
    return DirectoryListing(
      path: resolved,
      parent: parent == resolved ? null : parent,
      entries: entries,
    );
  }
}
