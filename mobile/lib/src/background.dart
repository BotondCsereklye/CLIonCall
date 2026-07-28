import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'notifications.dart';
import 'services.dart';

const usageBackgroundTask = 'codex-on-call-usage-check';

@pragma('vm:entry-point')
void usageCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    if (taskName != usageBackgroundTask &&
        taskName != Workmanager.iOSBackgroundTask) {
      return true;
    }
    try {
      final connection = await SecureConnectionStore().read();
      if (connection == null) return true;
      final usage = await HttpRemoteGateway().fetchUsage(connection);
      await FlutterUsageNotifications().sync(usage);
      return true;
    } catch (_) {
      return false;
    }
  });
}

class BackgroundUsageMonitor {
  static Future<void> initialize() async {
    await Workmanager().initialize(usageCallbackDispatcher);
    if (Platform.isAndroid) {
      await Workmanager().registerPeriodicTask(
        usageBackgroundTask,
        usageBackgroundTask,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    }
  }
}
