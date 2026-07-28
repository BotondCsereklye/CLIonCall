import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'models.dart';

abstract interface class UsageNotifications {
  Future<void> sync(UsageOverview overview);
}

class NoopUsageNotifications implements UsageNotifications {
  const NoopUsageNotifications();

  @override
  Future<void> sync(UsageOverview overview) async {}
}

class FlutterUsageNotifications implements UsageNotifications {
  FlutterUsageNotifications({
    FlutterLocalNotificationsPlugin? plugin,
    FlutterSecureStorage? storage,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _storage = storage ?? const FlutterSecureStorage();

  final FlutterLocalNotificationsPlugin _plugin;
  final FlutterSecureStorage _storage;
  bool _initialized = false;

  Future<void> initialize({bool requestPermission = true}) async {
    if (_initialized) return;
    tz.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    if (requestPermission) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
    _initialized = true;
  }

  @override
  Future<void> sync(UsageOverview overview) async {
    await initialize(requestPermission: false);
    for (final provider in overview.providers) {
      final name = provider.id == 'codex' ? 'Codex' : 'Claude';
      final notificationId = provider.id == 'codex' ? 4101 : 4102;
      if (provider.exhausted) {
        final marker =
            '${provider.id}:${provider.resetsAt?.toIso8601String() ?? 'unknown'}';
        final exhaustedKey = 'usage.lastExhausted.${provider.id}';
        if (await _storage.read(key: exhaustedKey) != marker) {
          await _plugin.show(
            id: notificationId + 100,
            title: '$name-Kontingent aufgebraucht',
            body: 'Dein $name-Nutzungskontingent ist vollständig verbraucht.',
            notificationDetails: _details(),
          );
          await _storage.write(key: exhaustedKey, value: marker);
        }
      }
      final reset = provider.resetsAt;
      if (reset != null && reset.isAfter(DateTime.now())) {
        await _plugin.cancel(id: notificationId);
        await _plugin.zonedSchedule(
          id: notificationId,
          title: '$name ist wieder verfügbar',
          body: 'Dein $name-Nutzungskontingent wurde zurückgesetzt.',
          scheduledDate: tz.TZDateTime.from(reset.toUtc(), tz.UTC),
          notificationDetails: _details(),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    }
  }

  static NotificationDetails _details() {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        'usage_limits',
        'Nutzungskontingente',
        channelDescription: 'Meldungen zu Codex- und Claude-Kontingenten',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );
  }
}
