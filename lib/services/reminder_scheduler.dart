import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../db/app_database.dart';

/// Tap handler: receives the event id from a notification payload.
typedef NotificationTapHandler = void Function(String? eventId);

class ReminderScheduler {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _inited = false;
  NotificationTapHandler? onTap;

  Future<void> init() async {
    if (_inited) return;
    tz.initializeTimeZones();
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
      onDidReceiveNotificationResponse: (resp) => onTap?.call(resp.payload),
    );
    // App launched by tapping a notification.
    final launch = await _plugin.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload;
    if (launch?.didNotificationLaunchApp == true && payload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onTap?.call(payload));
    }
    _inited = true;
  }

  Future<bool> requestPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final granted = await android?.requestNotificationsPermission();
    return granted ?? true;
  }

  DateTime computeReminderAt(CalendarEvent e) {
    if (e.reminderAt != null) return e.reminderAt!;
    if (e.allDay || e.startTime == null) {
      final day = DateTime(e.dueDate.year, e.dueDate.month, e.dueDate.day);
      return DateTime(day.year, day.month, day.day - 1, 9, 0);
    }
    return (e.startTime ?? e.dueDate).subtract(const Duration(hours: 1));
  }

  int _notifId(String eventId) => eventId.hashCode & 0x7FFFFFFF;

  Future<void> schedule(CalendarEvent e) async {
    if (!e.reminderEnabled) return;
    await init();
    final at = computeReminderAt(e);
    if (at.isBefore(DateTime.now())) return;
    final title = e.allDay || e.startTime == null
        ? '${e.title} tomorrow'
        : '${e.title} in 1 hour';
    final body = e.allDay || e.startTime == null
        ? 'Due on ${_fmt(e.dueDate)}. Tap to view.'
        : 'Starts at ${_fmtTime(e.startTime!)}. Tap to view.';
    await _plugin.zonedSchedule(
      _notifId(e.id),
      title,
      body,
      tz.TZDateTime.from(at, tz.local),
      _details(),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      payload: e.id,
    );
  }

  /// Shows a notification right away (used for "notify me now" / test).
  Future<void> showNow(String title, String body, {String? payload}) async {
    await init();
    await _plugin.show(
      payload?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      _details(),
      payload: payload,
    );
  }

  Future<void> cancel(String eventId) async {
    await init();
    await _plugin.cancel(_notifId(eventId));
  }

  Future<void> cancelAll() async {
    await init();
    await _plugin.cancelAll();
  }

  Future<void> rescheduleAll(List<CalendarEvent> events) async {
    for (final e in events) {
      await cancel(e.id);
      if (e.status == 'active' && e.reminderEnabled) {
        await schedule(e);
      }
    }
  }

  NotificationDetails _details() => const NotificationDetails(
        android: AndroidNotificationDetails(
          'calendar_reminders',
          'Calendar reminders',
          channelDescription: 'Reminders for upcoming events',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );

  String _fmt(DateTime d) => '${_month(d.month)} ${d.day}';
  String _fmtTime(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    final ap = d.hour < 12 ? 'AM' : 'PM';
    return '$h:$m $ap';
  }

  String _month(int m) => const [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m - 1];
}
