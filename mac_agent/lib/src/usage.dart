import 'dart:convert';
import 'dart:io';
import 'dart:math';

enum UsageStatus { available, unavailable, unknown }

enum UsageWindowKind { short, weekly }

class UsageWindow {
  const UsageWindow({
    required this.kind,
    required this.remainingPercent,
    this.resetsAt,
  });

  final UsageWindowKind kind;
  final double remainingPercent;
  final DateTime? resetsAt;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'remainingPercent': remainingPercent,
    'usedPercent': 100 - remainingPercent,
    'resetsAt': resetsAt?.toUtc().toIso8601String(),
  };
}

class UsageProvider {
  const UsageProvider({
    required this.id,
    required this.status,
    this.windows = const [],
    this.message,
  });

  final String id;
  final UsageStatus status;
  final List<UsageWindow> windows;
  final String? message;

  Map<String, Object?> toJson() {
    final mostConstrained = windows.isEmpty
        ? null
        : windows.reduce(
            (a, b) => a.remainingPercent <= b.remainingPercent ? a : b,
          );
    return {
      'id': id,
      'status': status.name,
      'remainingPercent': mostConstrained?.remainingPercent,
      'exhausted': mostConstrained?.remainingPercent == 0,
      'windows': windows.map((window) => window.toJson()).toList(),
      if (message != null) 'message': message,
    };
  }
}

class UsageOverview {
  const UsageOverview({required this.checkedAt, required this.providers});

  final DateTime checkedAt;
  final List<UsageProvider> providers;

  Map<String, Object?> toJson() => {
    'checkedAt': checkedAt.toUtc().toIso8601String(),
    'providers': providers.map((provider) => provider.toJson()).toList(),
  };
}

abstract interface class UsageReader {
  Future<UsageOverview> read();
}

class UnavailableUsageReader implements UsageReader {
  UsageProvider get claude => const UsageProvider(
    id: 'claude',
    status: UsageStatus.unavailable,
    message: 'Keine aktuelle Claude-Nutzungsmessung gefunden.',
  );

  @override
  Future<UsageOverview> read() async => UsageOverview(
    checkedAt: DateTime.now().toUtc(),
    providers: [
      const UsageProvider(id: 'codex', status: UsageStatus.unknown),
      claude,
    ],
  );
}

class LocalUsageReader implements UsageReader {
  LocalUsageReader({
    required this.codexSessionsDirectory,
    this.claudeDesktopHistoryFile,
    this.claudeUsageFile,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Directory codexSessionsDirectory;

  /// Von Claude Desktop gepflegter Nutzungsverlauf. Er enthält Prozentwerte,
  /// aber keine Anmeldedaten; Organisationskennungen werden nicht ausgewertet.
  final File? claudeDesktopHistoryFile;

  /// Von `scripts/claude-usage-statusline.sh` gepflegte Momentaufnahme des
  /// `rate_limits`-Felds, das Claude Code an statusLine-Skripte liefert.
  final File? claudeUsageFile;
  final DateTime Function() _now;

  @override
  Future<UsageOverview> read() async {
    final checkedAt = _now().toUtc();
    final codex = await _readCodex(checkedAt);
    final claude = await _readClaude(checkedAt);
    return UsageOverview(checkedAt: checkedAt, providers: [codex, claude]);
  }

  Future<UsageProvider> _readClaude(DateTime checkedAt) async {
    String? statuslineText;
    final statuslineFile = claudeUsageFile;
    if (statuslineFile != null && await statuslineFile.exists()) {
      try {
        statuslineText = await _readLimitedText(
          statuslineFile,
          maxBytes: 64 * 1024,
        );
      } catch (_) {
        statuslineText = null;
      }
    }

    UsageProvider? desktopResult;
    final desktopFile = claudeDesktopHistoryFile;
    if (desktopFile != null && await desktopFile.exists()) {
      try {
        desktopResult = parseClaudeDesktopHistory(
          await _readLimitedText(desktopFile, maxBytes: 2 * 1024 * 1024),
          checkedAt: checkedAt,
          statuslineText: statuslineText,
        );
        if (desktopResult.status == UsageStatus.available) {
          return desktopResult;
        }
      } catch (_) {
        desktopResult = const UsageProvider(
          id: 'claude',
          status: UsageStatus.unknown,
          message: 'Claude-Desktop-Nutzung konnte nicht gelesen werden.',
        );
      }
    }

    if (statuslineText != null) {
      return parseClaudeStatusline(statuslineText, checkedAt: checkedAt);
    }
    return desktopResult ?? UnavailableUsageReader().claude;
  }

  static Future<String> _readLimitedText(
    File file, {
    required int maxBytes,
  }) async {
    if (await file.length() > maxBytes) {
      throw const FormatException('Nutzungsdatei ist unerwartet groß.');
    }
    return file.readAsString();
  }

  static UsageProvider parseClaudeDesktopHistory(
    String text, {
    required DateTime checkedAt,
    String? statuslineText,
  }) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map || decoded['samples'] is! List) {
        return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
      }
      final samples = <_ClaudeUsageSample>[];
      for (final value in decoded['samples'] as List) {
        if (value is! Map || value['t'] is! num || value['u'] is! Map) {
          continue;
        }
        final usage = value['u'] as Map;
        final fiveHour = _validPercentage(usage['fh']);
        final sevenDay = _validPercentage(usage['sd']);
        if (fiveHour == null && sevenDay == null) continue;
        final at = DateTime.fromMillisecondsSinceEpoch(
          (value['t'] as num).toInt(),
          isUtc: true,
        );
        if (at.isAfter(checkedAt.add(const Duration(minutes: 5)))) continue;
        samples.add(
          _ClaudeUsageSample(
            at: at,
            fiveHourUsed: fiveHour,
            sevenDayUsed: sevenDay,
          ),
        );
      }
      samples.sort((a, b) => a.at.compareTo(b.at));
      if (samples.isEmpty) {
        return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
      }
      final latest = samples.last;
      if (checkedAt.difference(latest.at) > const Duration(minutes: 20)) {
        return const UsageProvider(
          id: 'claude',
          status: UsageStatus.unknown,
          message:
              'Die letzte Claude-Desktop-Messung ist älter als 20 Minuten.',
        );
      }

      final resetHints = <UsageWindowKind, DateTime>{};
      if (statuslineText != null) {
        final statusline = parseClaudeStatusline(
          statuslineText,
          checkedAt: checkedAt,
        );
        if (statusline.status == UsageStatus.available) {
          for (final window in statusline.windows) {
            final reset = window.resetsAt;
            if (reset != null && reset.isAfter(checkedAt)) {
              resetHints[window.kind] = reset;
            }
          }
        }
      }

      final windows = <UsageWindow>[];
      final fiveHour = latest.fiveHourUsed;
      if (fiveHour != null) {
        windows.add(
          UsageWindow(
            kind: UsageWindowKind.short,
            remainingPercent: 100 - fiveHour,
            resetsAt:
                resetHints[UsageWindowKind.short] ??
                _inferClaudeReset(
                  samples,
                  checkedAt: checkedAt,
                  duration: const Duration(hours: 5),
                  usedPercentage: (sample) => sample.fiveHourUsed,
                ),
          ),
        );
      }
      final sevenDay = latest.sevenDayUsed;
      if (sevenDay != null) {
        windows.add(
          UsageWindow(
            kind: UsageWindowKind.weekly,
            remainingPercent: 100 - sevenDay,
            resetsAt:
                resetHints[UsageWindowKind.weekly] ??
                _inferClaudeReset(
                  samples,
                  checkedAt: checkedAt,
                  duration: const Duration(days: 7),
                  usedPercentage: (sample) => sample.sevenDayUsed,
                ),
          ),
        );
      }
      return UsageProvider(
        id: 'claude',
        status: windows.isEmpty ? UsageStatus.unknown : UsageStatus.available,
        windows: windows,
      );
    } catch (_) {
      return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
    }
  }

  static double? _validPercentage(Object? value) {
    if (value is! num || !value.isFinite) return null;
    return value.toDouble().clamp(0, 100);
  }

  static DateTime? _inferClaudeReset(
    List<_ClaudeUsageSample> allSamples, {
    required DateTime checkedAt,
    required Duration duration,
    required double? Function(_ClaudeUsageSample sample) usedPercentage,
  }) {
    final samples = allSamples
        .where((sample) => usedPercentage(sample) != null)
        .toList();
    if (samples.isEmpty || usedPercentage(samples.last)! <= 0) return null;

    DateTime? start;
    for (var index = samples.length - 2; index >= 0; index--) {
      final before = usedPercentage(samples[index])!;
      final after = usedPercentage(samples[index + 1])!;
      if (after > 0 && (before <= 0 || after < before - 0.5)) {
        start = samples[index + 1].at;
        break;
      }
    }
    start ??= samples.first.at;
    final candidate = start.add(duration);
    return candidate.isAfter(checkedAt) ? candidate : null;
  }

  static UsageProvider parseClaudeStatusline(
    String text, {
    required DateTime checkedAt,
  }) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
      }
      final checkedAtField = decoded['checkedAt'];
      if (checkedAtField is String) {
        final snapshotTime = DateTime.tryParse(checkedAtField);
        if (snapshotTime != null &&
            checkedAt.difference(snapshotTime.toUtc()) >
                const Duration(hours: 12)) {
          return const UsageProvider(
            id: 'claude',
            status: UsageStatus.unknown,
            message: 'Die letzte Claude-Messung ist älter als 12 Stunden.',
          );
        }
      }
      final windows = <UsageWindow>[];
      for (final entry in const {
        'five_hour': UsageWindowKind.short,
        'seven_day': UsageWindowKind.weekly,
      }.entries) {
        final value = decoded[entry.key];
        if (value is! Map) continue;
        final used = value['used_percentage'];
        if (used is! num) continue;
        final resetSeconds = value['resets_at'];
        windows.add(
          UsageWindow(
            kind: entry.value,
            remainingPercent: (100 - used.toDouble()).clamp(0, 100),
            resetsAt: resetSeconds is num
                ? DateTime.fromMillisecondsSinceEpoch(
                    resetSeconds.toInt() * 1000,
                    isUtc: true,
                  )
                : null,
          ),
        );
      }
      if (windows.isEmpty) {
        return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
      }
      return UsageProvider(
        id: 'claude',
        status: UsageStatus.available,
        windows: windows,
      );
    } catch (_) {
      return const UsageProvider(id: 'claude', status: UsageStatus.unknown);
    }
  }

  Future<UsageProvider> _readCodex(DateTime checkedAt) async {
    try {
      File? newest;
      DateTime? newestModified;
      if (await codexSessionsDirectory.exists()) {
        await for (final entity in codexSessionsDirectory.list(
          recursive: true,
        )) {
          if (entity is! File ||
              !RegExp(r'rollout-.*\.jsonl$').hasMatch(entity.path)) {
            continue;
          }
          final modified = await entity.lastModified();
          if (newestModified == null || modified.isAfter(newestModified)) {
            newest = entity;
            newestModified = modified;
          }
        }
      }
      if (newest == null || newestModified == null) {
        return const UsageProvider(id: 'codex', status: UsageStatus.unknown);
      }
      if (checkedAt.difference(newestModified.toUtc()) >
          const Duration(hours: 12)) {
        return const UsageProvider(
          id: 'codex',
          status: UsageStatus.unknown,
          message: 'Die letzte Codex-Messung ist älter als 12 Stunden.',
        );
      }
      final handle = await newest.open();
      try {
        final length = await handle.length();
        final start = max(0, length - 512 * 1024);
        await handle.setPosition(start);
        final text = utf8.decode(await handle.read(length - start));
        return parseCodexJsonl(text, checkedAt: checkedAt);
      } finally {
        await handle.close();
      }
    } catch (_) {
      return const UsageProvider(
        id: 'codex',
        status: UsageStatus.unknown,
        message: 'Codex-Nutzung konnte nicht gelesen werden.',
      );
    }
  }

  static UsageProvider parseCodexJsonl(
    String text, {
    required DateTime checkedAt,
  }) {
    for (final line in text.split('\n').reversed) {
      if (!line.contains('"rate_limits"')) continue;
      try {
        final decoded = jsonDecode(line);
        final limits = _findRateLimits(decoded);
        if (limits == null) continue;
        final windows = <UsageWindow>[];
        for (final key in ['primary', 'secondary']) {
          final value = limits[key];
          if (value is! Map) continue;
          final used = value['used_percent'];
          if (used is! num) continue;
          final minutes = value['window_minutes'];
          final resetSeconds = value['resets_at'];
          windows.add(
            UsageWindow(
              kind: minutes is num && minutes > 1440
                  ? UsageWindowKind.weekly
                  : UsageWindowKind.short,
              remainingPercent: (100 - used.toDouble()).clamp(0, 100),
              resetsAt: resetSeconds is num
                  ? DateTime.fromMillisecondsSinceEpoch(
                      resetSeconds.toInt() * 1000,
                      isUtc: true,
                    )
                  : null,
            ),
          );
        }
        if (windows.isNotEmpty) {
          return UsageProvider(
            id: 'codex',
            status: UsageStatus.available,
            windows: windows,
          );
        }
      } catch (_) {
        continue;
      }
    }
    return const UsageProvider(id: 'codex', status: UsageStatus.unknown);
  }

  static Map<String, dynamic>? _findRateLimits(Object? value, [int depth = 0]) {
    if (depth > 6 || value is! Map) return null;
    final rateLimits = value['rate_limits'];
    if (rateLimits is Map) return rateLimits.cast<String, dynamic>();
    for (final nested in value.values) {
      final found = _findRateLimits(nested, depth + 1);
      if (found != null) return found;
    }
    return null;
  }
}

class _ClaudeUsageSample {
  const _ClaudeUsageSample({
    required this.at,
    required this.fiveHourUsed,
    required this.sevenDayUsed,
  });

  final DateTime at;
  final double? fiveHourUsed;
  final double? sevenDayUsed;
}
