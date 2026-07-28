import 'package:codex_on_call/src/models.dart';
import 'package:codex_on_call/src/notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no-op notifications accept an empty usage overview', () async {
    const notifications = NoopUsageNotifications();

    await notifications.sync(
      UsageOverview(
        checkedAt: DateTime.utc(2026, 7, 25),
        providers: const <UsageProvider>[],
      ),
    );
  });
}
