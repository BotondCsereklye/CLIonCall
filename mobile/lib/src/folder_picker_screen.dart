import 'package:flutter/material.dart';

import 'models.dart';
import 'services.dart';

class FolderPickerScreen extends StatefulWidget {
  const FolderPickerScreen({
    super.key,
    required this.gateway,
    required this.connection,
  });

  final RemoteGateway gateway;
  final ConnectionConfig connection;

  @override
  State<FolderPickerScreen> createState() => _FolderPickerScreenState();
}

class _FolderPickerScreenState extends State<FolderPickerScreen> {
  DirectoryListing? _listing;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? path}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final listing = await widget.gateway.browse(
        widget.connection,
        path: path,
      );
      setState(() => _listing = listing);
    } catch (error) {
      setState(() {
        _error = error is RemoteException
            ? error.message
            : 'Ordner konnte nicht geladen werden.';
      });
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _choose() async {
    final listing = _listing;
    if (listing == null || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.gateway.setWorkspace(widget.connection, listing.path);
      if (mounted) Navigator.pop(context, listing.path);
    } catch (error) {
      setState(() {
        _error = error is RemoteException
            ? error.message
            : 'Ordner konnte nicht gespeichert werden.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Projektordner wählen'),
        actions: [
          TextButton(
            onPressed: listing == null || _saving ? null : _choose,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Verwenden'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (listing != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.folder_open_rounded,
                      size: 18,
                      color: Colors.white54,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        listing.path,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xffff8e8e)),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : listing == null
                  ? const SizedBox.shrink()
                  : ListView(
                      children: [
                        if (listing.parent != null)
                          ListTile(
                            leading: const Icon(Icons.arrow_upward_rounded),
                            title: const Text('..'),
                            onTap: () => _load(path: listing.parent),
                          ),
                        for (final entry in listing.entries)
                          ListTile(
                            key: Key('folder-entry-${entry.path}'),
                            leading: const Icon(Icons.folder_rounded),
                            title: Text(entry.name),
                            onTap: () => _load(path: entry.path),
                          ),
                        if (listing.entries.isEmpty && listing.parent != null)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'Keine Unterordner.',
                              style: TextStyle(color: Colors.white38),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
