import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/chat_screen.dart';
import 'src/controller.dart';
import 'src/folder_picker_screen.dart';
import 'src/models.dart';

class CodexOnCallApp extends StatefulWidget {
  const CodexOnCallApp({super.key, required this.controller});

  final OnCallController controller;

  @override
  State<CodexOnCallApp> createState() => _CodexOnCallAppState();
}

class _CodexOnCallAppState extends State<CodexOnCallApp> {
  @override
  void initState() {
    super.initState();
    widget.controller.initialize();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Codex On Call',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff8cffb1),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xff090c0b),
        fontFamily: 'SF Pro Display',
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xff171c19),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(18)),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      home: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          return widget.controller.isPaired
              ? HomeScreen(controller: widget.controller)
              : PairingScreen(controller: widget.controller);
        },
      ),
    );
  }
}

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, required this.controller});

  final OnCallController controller;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _address = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
          children: [
            const _BrandMark(),
            const SizedBox(height: 52),
            Text(
              'Mit deinem Mac verbinden',
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                height: 1.02,
                letterSpacing: -1.5,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Zum ersten Koppeln müssen Mac und Handy im selben WLAN sein. '
              'Fernzugriff für andere WLANs kannst du danach einrichten.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: Colors.white60,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 34),
            TextField(
              key: const Key('mac-address-field'),
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Mac-Adresse',
                hintText: '192.168.1.210',
                prefixIcon: Icon(Icons.laptop_mac_rounded),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('pairing-code-field'),
              controller: _code,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: const InputDecoration(
                labelText: '6-stelliger Code',
                hintText: '482913',
                prefixIcon: Icon(Icons.lock_outline_rounded),
              ),
            ),
            if (widget.controller.error != null) ...[
              const SizedBox(height: 14),
              _StatusBanner(
                text: widget.controller.error!,
                color: const Color(0xffff8e8e),
              ),
            ],
            const SizedBox(height: 22),
            FilledButton(
              onPressed: widget.controller.isBusy
                  ? null
                  : () async {
                      try {
                        await widget.controller.pair(
                          address: _address.text,
                          code: _code.text,
                        );
                      } catch (_) {}
                    },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(58),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: widget.controller.isBusy
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text(
                      'Verbinden',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.controller});

  final OnCallController controller;

  @override
  Widget build(BuildContext context) {
    final connection = controller.connection!;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          children: [
            Row(
              children: [
                const _BrandMark(compact: true),
                const Spacer(),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz_rounded),
                  onSelected: (value) {
                    if (value == 'disconnect') controller.disconnect();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'disconnect',
                      child: Text('Verbindung trennen'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 34),
            Text(
              'Dein Mac.\nEin Fingertipp.',
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                height: 1.02,
                letterSpacing: -1.5,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xff151a17),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white10),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                      color: Color(0xff263c2d),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.laptop_mac_rounded,
                      color: Color(0xff8cffb1),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          connection.machineName,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const _OnlineDot(),
                            const SizedBox(width: 7),
                            Text(
                              connection.remoteEndpoint == null
                                  ? 'Sicher gekoppelt'
                                  : 'Überall erreichbar',
                              style: TextStyle(
                                color: connection.remoteEndpoint == null
                                    ? Colors.white54
                                    : const Color(0xff8cffb1),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('remote-access-button'),
                    tooltip: connection.remoteEndpoint == null
                        ? 'Fernzugriff einrichten'
                        : 'Fernzugriff bearbeiten',
                    onPressed: controller.isBusy
                        ? null
                        : () => _showRemoteAccessDialog(context, controller),
                    icon: Icon(
                      connection.remoteEndpoint == null
                          ? Icons.public_rounded
                          : Icons.vpn_lock_rounded,
                      color: connection.remoteEndpoint == null
                          ? Colors.white54
                          : const Color(0xff8cffb1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('connection-mode-selector'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xff151a17),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Verbindungsweg',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ConnectionMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: ConnectionMode.automatic,
                          label: Text('Auto'),
                        ),
                        ButtonSegment(
                          value: ConnectionMode.tailscale,
                          label: Text(
                            'Tailscale',
                            key: Key('connection-mode-tailscale'),
                          ),
                        ),
                        ButtonSegment(
                          value: ConnectionMode.local,
                          label: Text(
                            'Lokal',
                            key: Key('connection-mode-local'),
                          ),
                        ),
                      ],
                      selected: {connection.connectionMode},
                      onSelectionChanged: controller.isBusy
                          ? null
                          : (selection) async {
                              try {
                                await controller.setConnectionMode(
                                  selection.single,
                                );
                              } catch (_) {}
                            },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    switch (connection.connectionMode) {
                      ConnectionMode.automatic =>
                        'Tailscale zuerst, lokales WLAN als Rückfall.',
                      ConnectionMode.tailscale =>
                        'Nur die sichere Tailscale-Adresse verwenden.',
                      ConnectionMode.local =>
                        'Nur die gespeicherte lokale Adresse verwenden.',
                    },
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              key: const Key('workspace-button'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => _openFolderPicker(context, controller),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xff151a17),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.folder_rounded,
                      size: 18,
                      color: Color(0xff8cffb1),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        controller.workspaceLabel,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Colors.white38,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                const Text(
                  'Nutzung',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Kontingente aktualisieren',
                  onPressed: controller.isBusy
                      ? null
                      : () => controller.refreshUsage(),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _UsageCard(
                    title: 'Codex',
                    provider: controller.usage?.provider('codex'),
                    color: const Color(0xff8cffb1),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _UsageCard(
                    title: 'Claude',
                    provider: controller.usage?.provider('claude'),
                    color: const Color(0xffffb38a),
                    onStartTimer: controller.startClaudeLimitTimer,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _PrimaryAction(
              busy: controller.isBusy,
              onPressed: () => _run(controller, RemoteAction.all),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _SmallAction(
                    icon: Icons.wb_sunny_outlined,
                    label: 'Mac wecken',
                    onPressed: controller.isBusy
                        ? null
                        : () => _run(controller, RemoteAction.wake),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SmallAction(
                    icon: Icons.code_rounded,
                    label: 'Codex',
                    onPressed: controller.isBusy
                        ? null
                        : () => _run(controller, RemoteAction.codex),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SmallAction(
                    icon: Icons.auto_awesome_outlined,
                    label: 'Claude',
                    onPressed: controller.isBusy
                        ? null
                        : () => _run(controller, RemoteAction.claude),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _SmallAction(
                    key: const Key('codex-chat-button'),
                    icon: Icons.chat_bubble_outline_rounded,
                    label: 'Codex-Chat',
                    onPressed: () =>
                        _openChat(context, controller, ChatTool.codex),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SmallAction(
                    key: const Key('claude-chat-button'),
                    icon: Icons.chat_bubble_outline_rounded,
                    label: 'Claude-Chat',
                    onPressed: () =>
                        _openChat(context, controller, ChatTool.claude),
                  ),
                ),
              ],
            ),
            if (controller.message != null) ...[
              const SizedBox(height: 16),
              _StatusBanner(
                text: controller.message!,
                color: const Color(0xff8cffb1),
              ),
            ],
            if (controller.error != null) ...[
              const SizedBox(height: 16),
              _StatusBanner(
                text: controller.error!,
                color: const Color(0xffff8e8e),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static Future<void> _run(
    OnCallController controller,
    RemoteAction action,
  ) async {
    try {
      await controller.runAction(action);
    } catch (_) {}
  }

  static void _openChat(
    BuildContext context,
    OnCallController controller,
    ChatTool tool,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          gateway: controller.gateway,
          connection: controller.connection!,
          tool: tool,
        ),
      ),
    );
  }

  static Future<void> _openFolderPicker(
    BuildContext context,
    OnCallController controller,
  ) async {
    await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => FolderPickerScreen(
          gateway: controller.gateway,
          connection: controller.connection!,
        ),
      ),
    );
    await controller.refreshWorkspace();
  }

  static Future<void> _showRemoteAccessDialog(
    BuildContext context,
    OnCallController controller,
  ) async {
    var address = controller.connection?.remoteEndpoint ?? '';
    String? fieldError;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Andere WLANs'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Trage die HTTPS-Adresse ein, die das '
                'Tailscale-Einrichtungsskript auf dem Mac anzeigt.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('remote-address-field'),
                initialValue: address,
                onChanged: (value) => address = value,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Tailscale-HTTPS-Adresse',
                  hintText: 'https://mein-mac.example.ts.net',
                  errorText: fieldError,
                  prefixIcon: const Icon(Icons.vpn_lock_rounded),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Tailscale muss auf Mac und Handy aktiv sein. '
                'Der Mac bleibt nur am Netzteil in Bereitschaft.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
          actions: [
            if (controller.connection?.remoteEndpoint != null)
              TextButton(
                onPressed: () async {
                  await controller.disableRemoteAccess();
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                },
                child: const Text('Deaktivieren'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await controller.configureRemoteAccess(address);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                } on FormatException catch (error) {
                  setState(() => fieldError = error.message);
                }
              },
              child: const Text('Speichern'),
            ),
          ],
        ),
      ),
    );
  }
}

class _UsageCard extends StatelessWidget {
  const _UsageCard({
    required this.title,
    required this.provider,
    required this.color,
    this.onStartTimer,
  });

  final String title;
  final UsageProvider? provider;
  final Color color;
  final VoidCallback? onStartTimer;

  @override
  Widget build(BuildContext context) {
    final remaining = provider?.remainingPercent;
    return Container(
      constraints: const BoxConstraints(minHeight: 154),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xff151a17),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            remaining == null
                ? provider?.status == UsageAvailability.unavailable
                      ? 'Nicht automatisch messbar'
                      : 'Noch keine Messung'
                : remaining <= 0
                ? 'Limit erreicht'
                : '${remaining.round()} % übrig',
            style: TextStyle(
              color: remaining != null && remaining <= 5
                  ? const Color(0xffff8e8e)
                  : Colors.white,
              fontSize: remaining == null ? 13 : 21,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          if (provider?.windows.isNotEmpty ?? false) ...[
            const SizedBox(height: 14),
            for (final window in provider!.windows) ...[
              _UsageWindowLine(window: window),
              if (window != provider!.windows.last) const SizedBox(height: 12),
            ],
          ] else ...[
            const SizedBox(height: 10),
            if (provider?.resetsAt != null)
              StreamBuilder<int>(
                stream: Stream<int>.periodic(
                  const Duration(minutes: 1),
                  (value) => value,
                ),
                initialData: 0,
                builder: (_, _) => Text(
                  _countdown(provider!.resetsAt!),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              )
            else if (onStartTimer != null)
              TextButton(
                onPressed: onStartTimer,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 32),
                ),
                child: const Text('5h-Timer starten'),
              )
            else
              const Text(
                'Reset noch unbekannt',
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
          ],
        ],
      ),
    );
  }

  static String _countdown(DateTime reset) {
    final difference = reset.difference(DateTime.now());
    if (difference <= Duration.zero) return 'Reset wird geprüft …';
    final days = difference.inDays;
    final hours = difference.inHours.remainder(24);
    final minutes = difference.inMinutes.remainder(60);
    if (days > 0) return 'Reset in ${days}T ${hours}Std';
    if (hours > 0) return 'Reset in ${hours}Std ${minutes}Min';
    return 'Reset in $minutes Min';
  }
}

class _UsageWindowLine extends StatelessWidget {
  const _UsageWindowLine({required this.window});

  final UsageWindow window;

  @override
  Widget build(BuildContext context) {
    final label = switch (window.kind) {
      UsageWindowKind.short => '5 Stunden',
      UsageWindowKind.weekly => '7 Tage',
      UsageWindowKind.unknown => 'Kontingent',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '${window.usedPercent.round()} % genutzt · '
          '${window.remainingPercent.round()} % übrig',
          style: const TextStyle(color: Colors.white, fontSize: 11),
        ),
        if (window.resetsAt != null) ...[
          const SizedBox(height: 3),
          StreamBuilder<int>(
            stream: Stream<int>.periodic(
              const Duration(minutes: 1),
              (value) => value,
            ),
            initialData: 0,
            builder: (_, _) => Text(
              _UsageCard._countdown(window.resetsAt!),
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ),
        ],
      ],
    );
  }
}

class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(110),
        backgroundColor: const Color(0xff8cffb1),
        foregroundColor: const Color(0xff07120a),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          Icon(
            busy ? Icons.hourglass_top_rounded : Icons.bolt_rounded,
            size: 34,
          ),
          const SizedBox(width: 18),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                busy ? 'Wird gestartet …' : 'Alles starten',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (!busy)
                const Text(
                  'Mac wecken · Codex · Claude',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SmallAction extends StatelessWidget {
  const _SmallAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(92),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        side: const BorderSide(color: Colors.white12),
        backgroundColor: const Color(0xff151a17),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 25),
          const SizedBox(height: 9),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 36 : 44,
          height: compact ? 36 : 44,
          decoration: BoxDecoration(
            color: const Color(0xff8cffb1),
            borderRadius: BorderRadius.circular(compact ? 11 : 14),
          ),
          child: Icon(
            Icons.bolt_rounded,
            color: const Color(0xff07120a),
            size: compact ? 24 : 30,
          ),
        ),
        const SizedBox(width: 11),
        Text(
          'CODEX ON CALL',
          style: TextStyle(
            fontSize: compact ? 14 : 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(text, style: TextStyle(color: color)),
    );
  }
}

class _OnlineDot extends StatelessWidget {
  const _OnlineDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: const BoxDecoration(
        color: Color(0xff8cffb1),
        shape: BoxShape.circle,
      ),
    );
  }
}
