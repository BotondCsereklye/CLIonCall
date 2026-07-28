import 'package:flutter/material.dart';

import 'app.dart';
import 'src/controller.dart';
import 'src/background.dart';
import 'src/services.dart';
import 'src/notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final notifications = FlutterUsageNotifications();
  await notifications.initialize();
  await BackgroundUsageMonitor.initialize();
  runApp(
    CodexOnCallApp(
      controller: OnCallController(
        store: SecureConnectionStore(),
        gateway: HttpRemoteGateway(),
        usageNotifications: notifications,
        claudeTimerStore: SecureClaudeTimerStore(),
      ),
    ),
  );
}
