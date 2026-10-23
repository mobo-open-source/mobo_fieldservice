import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// What the user asked for by tapping the running-timer notification.
class TimerNotificationIntent {
  final int taskId;

  /// 'open' (tapped the notification), 'stop' (Stop work) or 'finish'
  /// (Finish task).
  final String action;
  const TimerNotificationIntent(this.taskId, this.action);
}

/// The ongoing "timer is running" notification (Android), like the system
/// Clock app's: it keeps counting in the notification shade while the app is
/// in the background or closed, and offers Stop work / Finish task.
///
/// The count is drawn by Android itself (a chronometer), so it stays exact
/// without the app running. Stop / Finish open the app on that task, because
/// both need a photo before the timesheet is saved.
class TimerNotificationService {
  TimerNotificationService._();
  static final TimerNotificationService instance = TimerNotificationService._();

  static const _channelId = 'active_timer';
  static const _notificationId = 7001;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _permissionAsked = false;

  /// Set when a notification (or one of its buttons) is tapped. The home
  /// screen listens and opens the task; it is cleared once handled.
  final ValueNotifier<TimerNotificationIntent?> pendingIntent =
      ValueNotifier<TimerNotificationIntent?>(null);

  bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> init() async {
    if (!_supported || _ready) return;
    try {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: _onResponse,
      );
      _ready = true;

      // App was started from the notification (it was closed).
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true &&
          launch!.notificationResponse != null) {
        _onResponse(launch.notificationResponse!);
      }
    } catch (e) {
      debugPrint('TimerNotificationService.init failed: $e');
    }
  }

  void _onResponse(NotificationResponse r) {
    try {
      final data = jsonDecode(r.payload ?? '{}') as Map<String, dynamic>;
      final taskId = (data['taskId'] as num?)?.toInt();
      if (taskId == null) return;
      final action = switch (r.actionId) {
        'stop' => 'stop',
        'finish' => 'finish',
        _ => 'open',
      };
      pendingIntent.value = TimerNotificationIntent(taskId, action);
    } catch (e) {
      debugPrint('TimerNotificationService: bad payload: $e');
    }
  }

  /// Shows or refreshes the notification. [elapsed] is the time worked so
  /// far; while running it is drawn as a live chronometer.
  Future<void> show({
    required int taskId,
    required String title,
    required String project,
    required Duration elapsed,
    required bool paused,
  }) async {
    if (!_supported) return;
    try {
      if (!_ready) await init();
      if (!_ready) return;

      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (!_permissionAsked) {
        _permissionAsked = true;
        await android?.requestNotificationsPermission();
      }

      final base = DateTime.now().subtract(elapsed);
      String two(int n) => n.toString().padLeft(2, '0');
      final frozen =
          '${two(elapsed.inHours)}:${two(elapsed.inMinutes % 60)}:${two(elapsed.inSeconds % 60)}';

      final details = AndroidNotificationDetails(
        _channelId,
        'Running timer',
        channelDescription: 'Shows the work timer that is currently running',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        playSound: false,
        enableVibration: false,
        category: AndroidNotificationCategory.stopwatch,
        visibility: NotificationVisibility.public,
        // Live, system-drawn count (exact even when the app isn't running);
        // frozen text while paused.
        usesChronometer: !paused,
        showWhen: !paused,
        when: base.millisecondsSinceEpoch,
        subText: project.isEmpty ? null : project,
        actions: const [
          AndroidNotificationAction(
            'stop',
            'Stop work',
            showsUserInterface: true,
            cancelNotification: false,
          ),
          AndroidNotificationAction(
            'finish',
            'Finish task',
            showsUserInterface: true,
            cancelNotification: false,
          ),
        ],
      );

      await _plugin.show(
        _notificationId,
        title.isEmpty ? 'Timer running' : title,
        paused ? 'Paused at $frozen' : 'Timer running',
        NotificationDetails(android: details),
        payload: jsonEncode({'taskId': taskId}),
      );
    } catch (e) {
      debugPrint('TimerNotificationService.show failed: $e');
    }
  }

  Future<void> cancel() async {
    if (!_supported || !_ready) return;
    try {
      await _plugin.cancel(_notificationId);
    } catch (e) {
      debugPrint('TimerNotificationService.cancel failed: $e');
    }
  }
}
