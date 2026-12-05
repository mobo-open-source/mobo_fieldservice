import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/timer_notification_service.dart';

void main() {
  test('off Android the notification calls are harmless no-ops', () async {
    final s = TimerNotificationService.instance;
    await s.init();
    await s.show(
      taskId: 1,
      title: 'Task',
      project: 'Project',
      elapsed: const Duration(minutes: 5),
      paused: false,
    );
    await s.cancel();
    expect(s.pendingIntent.value, isNull);
  });
}
