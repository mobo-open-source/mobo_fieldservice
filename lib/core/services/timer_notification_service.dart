import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// What the user asked for by tapping the running-timer notification.
class TimerNotificationIntent {
  /// Id of the task the notification belongs to.
  final int taskId;

  /// 'open' (tapped the notification), 'stop' (Stop work) or 'finish'
  /// (Finish task).
  final String action;
  /// Creates an intent for [taskId] with the given [action].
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
  /// Shared singleton instance.
  static final TimerNotificationService instance = TimerNotificationService._();

  /// Android notification channel id for the running-timer notification.
  static const _channelId = 'active_timer';
  /// Fixed id of the single running-timer notification, so updates replace it.
  static const _notificationId = 7001;

  /// Underlying local notifications plugin.
  final _plugin = FlutterLocalNotificationsPlugin();
  /// Whether the plugin has been initialised successfully.
  bool _ready = false;
  /// Whether the notification permission prompt has already been shown this run.
  bool _permissionAsked = false;

  /// Set when a notification (or one of its buttons) is tapped. The home
  /// screen listens and opens the task; it is cleared once handled.
  final ValueNotifier<TimerNotificationIntent?> pendingIntent =
      ValueNotifier<TimerNotificationIntent?>(null);

  /// Whether ongoing timer notifications are supported (Android only).
  bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Initialises the notification plugin and handles a launch caused by tapping the notification.
  ///
  /// No-op on unsupported platforms or when already initialised; failures are
  /// ignored because the timer works without notifications.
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
    } catch (_) {
      // Notifications are optional; the timer works without them.
    }
  }

  /// Converts a tapped notification (or one of its action buttons) into a [TimerNotificationIntent] on [pendingIntent].
  ///
  /// Payloads that are malformed or lack a task id are ignored.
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
    } catch (_) {
      // A malformed payload just means the tap opens nothing.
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
    } catch (_) {
      // Showing the notification is best-effort.
    }
  }

  /// Removes the running-timer notification, initialising the plugin first if needed so a notification left by an earlier run can still be cleared.
  Future<void> cancel() async {
    if (!_supported) return;
    // A notification left by an earlier run (the app was closed or its
    // timer was cleared meanwhile) must be removable even if this service
    // hasn't been initialised yet.
    if (!_ready) await init();
    if (!_ready) return;
    try {
      await _plugin.cancel(_notificationId);
    } catch (_) {
      // Nothing to cancel if the plugin is unavailable.
    }
  }
}
