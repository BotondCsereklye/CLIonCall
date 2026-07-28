import 'package:flutter/material.dart';

import 'models.dart';
import 'services.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.gateway,
    required this.connection,
    required this.tool,
  });

  final RemoteGateway gateway;
  final ConnectionConfig connection;
  final ChatTool tool;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatEntry {
  const _ChatEntry({
    required this.text,
    required this.fromUser,
    this.isError = false,
  });

  final String text;
  final bool fromUser;
  final bool isError;
}

class _ChatScreenState extends State<ChatScreen> {
  final List<_ChatEntry> _entries = [];
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;

  Color get _accent => widget.tool == ChatTool.claude
      ? const Color(0xffffb38a)
      : const Color(0xff8cffb1);

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _entries.add(_ChatEntry(text: text, fromUser: true));
      _inputController.clear();
      _sending = true;
    });
    _scrollToEnd();
    try {
      final reply = await widget.gateway.sendChatMessage(
        widget.connection,
        widget.tool,
        text,
      );
      setState(() {
        _entries.add(
          _ChatEntry(text: reply.text, fromUser: false, isError: reply.isError),
        );
      });
    } catch (error) {
      setState(() {
        _entries.add(
          _ChatEntry(
            text: error is RemoteException
                ? error.message
                : 'Etwas ist schiefgelaufen.',
            fromUser: false,
            isError: true,
          ),
        );
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToEnd();
    }
  }

  Future<void> _startNewConversation() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await widget.gateway.sendChatMessage(
        widget.connection,
        widget.tool,
        '',
        reset: true,
      );
      setState(() => _entries.clear());
    } catch (_) {
      // The Mac may be unreachable; the next message will surface that.
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openHistory() async {
    if (_sending) return;
    final selected = await showModalBottomSheet<ChatSessionSummary>(
      context: context,
      backgroundColor: const Color(0xff10140f),
      isScrollControlled: true,
      builder: (context) => _HistorySheet(
        gateway: widget.gateway,
        connection: widget.connection,
        tool: widget.tool,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _sending = true);
    try {
      await widget.gateway.sendChatMessage(
        widget.connection,
        widget.tool,
        '',
        resumeSessionId: selected.id,
      );
      setState(() {
        _entries
          ..clear()
          ..add(
            _ChatEntry(
              text: 'Gespräch fortgesetzt: „${selected.preview}“',
              fromUser: false,
            ),
          );
      });
    } catch (error) {
      setState(() {
        _entries.add(
          _ChatEntry(
            text: error is RemoteException
                ? error.message
                : 'Etwas ist schiefgelaufen.',
            fromUser: false,
            isError: true,
          ),
        );
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Chat mit ${widget.tool.label}'),
        actions: [
          IconButton(
            key: const Key('chat-history-button'),
            tooltip: 'Verlauf',
            onPressed: _sending ? null : _openHistory,
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            tooltip: 'Neues Gespräch',
            onPressed: _entries.isEmpty || _sending
                ? null
                : _startNewConversation,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _entries.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          'Schreib ${widget.tool.label} eine Nachricht. Die '
                          'Antwort kommt direkt von deinem Mac.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ),
                    )
                  : ListView.builder(
                      key: const Key('chat-message-list'),
                      controller: _scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: _entries.length,
                      itemBuilder: (context, index) =>
                          _ChatBubble(entry: _entries[index], accent: _accent),
                    ),
            ),
            if (_sending)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _accent,
                  ),
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('chat-input-field'),
                        controller: _inputController,
                        enabled: !_sending,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: 'Nachricht an ${widget.tool.label} …',
                          filled: true,
                          fillColor: const Color(0xff151a17),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      key: const Key('chat-send-button'),
                      onPressed: _sending ? null : _send,
                      style: IconButton.styleFrom(
                        backgroundColor: _accent,
                        foregroundColor: const Color(0xff07120a),
                      ),
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.entry, required this.accent});

  final _ChatEntry entry;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final background = entry.isError
        ? const Color(0xff2a1414)
        : entry.fromUser
        ? accent
        : const Color(0xff151a17);
    final foreground = entry.isError
        ? const Color(0xffff8e8e)
        : entry.fromUser
        ? const Color(0xff07120a)
        : Colors.white;
    return Align(
      alignment: entry.fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(entry.text, style: TextStyle(color: foreground)),
      ),
    );
  }
}

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({
    required this.gateway,
    required this.connection,
    required this.tool,
  });

  final RemoteGateway gateway;
  final ConnectionConfig connection;
  final ChatTool tool;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  List<ChatSessionSummary>? _sessions;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final sessions = await widget.gateway.fetchChatSessions(
        widget.connection,
        widget.tool,
      );
      if (mounted) setState(() => _sessions = sessions);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is RemoteException
              ? error.message
              : 'Verlauf konnte nicht geladen werden.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Letzte Gespräche mit ${widget.tool.label}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Auch Gespräche aus VS Code, dem Terminal oder der Desktop-App.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xffff8e8e)),
                ),
              )
            else if (sessions == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (sessions.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Noch keine Gespräche in diesem Ordner gefunden.',
                  style: TextStyle(color: Colors.white54),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: sessions.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: Colors.white10),
                  itemBuilder: (context, index) {
                    final session = sessions[index];
                    return ListTile(
                      key: Key('history-entry-${session.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        session.preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${session.sourceLabel} · ${_relativeTime(session.updatedAt)}',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                      onTap: () => Navigator.pop(context, session),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _relativeTime(DateTime dateTime) {
    final difference = DateTime.now().difference(dateTime);
    if (difference.inMinutes < 1) return 'gerade eben';
    if (difference.inMinutes < 60) return 'vor ${difference.inMinutes} Min';
    if (difference.inHours < 24) return 'vor ${difference.inHours} Std';
    if (difference.inDays < 7) return 'vor ${difference.inDays} Tagen';
    return 'vor ${(difference.inDays / 7).floor()} Wochen';
  }
}
