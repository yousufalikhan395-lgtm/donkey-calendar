import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../db/app_database.dart';
import '../models/reminder_spec.dart';

/// Tap handler: receives the event id from a notification payload.
typedef NotificationTapHandler = void Function(String? eventId);

/// Schedules event reminders as local notifications.
///
/// An event can carry several reminder rules (see [ReminderSpec]); each rule
/// gets its own stable notification id so they can be cancelled individually.
class ReminderScheduler {
  static const channelReminders = 'calendar_reminders';
  static const channelAlerts = 'calendar_alerts';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _inited = false;
  bool _timezoneReady = false;
  NotificationTapHandler? onTap;

  bool get isReady => _inited;

  Future<void> init() async {
    if (_inited) return;
    tzdata.initializeTimeZones();
    await _initLocalTimezone();

    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: darwin),
      onDidReceiveNotificationResponse: (resp) => onTap?.call(resp.payload),
    );

    await _ensureChannels();

    // App launched by tapping a notification.
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if (launch?.didNotificationLaunchApp == true && payload != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onTap?.call(payload));
      }
    } catch (_) {}

    _inited = true;
  }

  /// Uses the device's real IANA zone (so DST is handled). Falls back to a
  /// fixed offset zone when the platform lookup is unavailable.
  Future<void> _initLocalTimezone() async {
    if (_timezoneReady) return;
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
      _timezoneReady = true;
      return;
    } catch (_) {}

    try {
      final offset = DateTime.now().timeZoneOffset;
      if (offset.inMinutes % 60 == 0) {
        final hours = offset.inHours;
        // Etc/GMT signs are inverted: Etc/GMT-5 == UTC+5.
        final name = 'Etc/GMT${hours >= 0 ? '-' : '+'}${hours.abs()}';
        tz.setLocalLocation(tz.getLocation(name));
      }
    } catch (_) {}
    _timezoneReady = true;
  }

  /// Creates the notification channels up-front.
  ///
  /// Android only lists channels after they exist, so creating them at startup
  /// makes the app's categories show up in system settings even before the
  /// first reminder fires.
  Future<void> _ensureChannels() async {
    if (kIsWeb) return;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    const channels = <AndroidNotificationChannel>[
      AndroidNotificationChannel(
        channelReminders,
        'Event reminders',
        description: 'Notifications before an event starts or is due',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ),
      AndroidNotificationChannel(
        channelAlerts,
        'Instant alerts',
        description: 'Notifications you ask the assistant to send right away',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ),
    ];
    for (final c in channels) {
      try {
        await android.createNotificationChannel(c);
      } catch (_) {}
    }
  }

  Future<bool> requestPermission() async {
    await init();
    var granted = true;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        granted = await android.requestNotificationsPermission() ?? true;
      }
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) {
        granted = await ios.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            granted;
      }
      final macos = _plugin.resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin>();
      if (macos != null) {
        granted = await macos.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            granted;
      }
    } catch (_) {
      granted = false;
    }
    return granted;
  }

  /// True when Android 12+ lets us post exact alarms.
  Future<bool> canScheduleExact() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return true;
      return await android.canScheduleExactNotifications() ?? true;
    } catch (_) {
      return true;
    }
  }

  /// The rules that actually apply to [e], with sensible defaults.
  List<ReminderSpec> specsFor(CalendarEvent e) {
    final stored = ReminderSpec.decode(e.remindersJson);
    if (stored.isNotEmpty) return stored;
    if (e.reminderAt != null) return [ReminderSpec(at: e.reminderAt)];
    final timed = !e.allDay && e.startTime != null;
    return [
      timed ? ReminderSpec.timedDefault : ReminderSpec.allDayDefault,
    ];
  }

  /// Base time a relative rule counts back from.
  DateTime _baseFor(CalendarEvent e) {
    if (!e.allDay && e.startTime != null) return e.startTime!;
    return DateTime(e.dueDate.year, e.dueDate.month, e.dueDate.day, 9, 0);
  }

  DateTime reminderTimeFor(CalendarEvent e, ReminderSpec spec) {
    if (spec.at != null) return spec.at!;
    return _baseFor(e).subtract(Duration(minutes: spec.minutesBefore ?? 0));
  }

  /// Kept for backwards compatibility: first upcoming reminder time.
  DateTime computeReminderAt(CalendarEvent e) {
    final specs = specsFor(e);
    final now = DateTime.now();
    final times = specs.map((s) => reminderTimeFor(e, s)).toList()..sort();
    for (final t in times) {
      if (t.isAfter(now)) return t;
    }
    return times.isEmpty ? _baseFor(e) : times.first;
  }

  /// Stable 32-bit id per (event, slot). Dart's String.hashCode is not
  /// guaranteed stable across runs/platforms, so we use FNV-1a.
  int _notificationId(String eventId, int slot) {
    var hash = 0x811C9DC5;
    for (final unit in eventId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final base = hash % 300000000;
    return base * 6 + slot;
  }

  static const int _maxSlots = 6;

  /// Cancels every slot for an event.
  Future<void> cancel(String eventId) async {
    await init();
    for (var slot = 0; slot < _maxSlots; slot++) {
      try {
        await _plugin.cancel(_notificationId(eventId, slot));
      } catch (_) {}
    }
  }

  /// Cancels and re-schedules all reminders for one event.
  Future<void> schedule(CalendarEvent e) async {
    await init();
    await cancel(e.id);
    if (!e.reminderEnabled || e.status != 'active') return;

    final specs = specsFor(e);
    final now = DateTime.now();
    final exact = await canScheduleExact();
    final mode = exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    var slot = 0;
    for (final spec in specs) {
      if (slot >= _maxSlots) break;
      final at = reminderTimeFor(e, spec);
      // A reminder in the past is useless; skip it instead of silently
      // leaving a dead notification id behind.
      if (!at.isAfter(now)) {
        slot++;
        continue;
      }
      try {
        await _plugin.zonedSchedule(
          _notificationId(e.id, slot),
          _titleFor(e, spec),
          _bodyFor(e, spec),
          tz.TZDateTime.from(at, tz.local),
          _details(spec, eventId: e.id),
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          payload: e.id,
        );
      } on PlatformException {
        // Exact alarms may be denied at runtime; retry inexactly.
        try {
          await _plugin.zonedSchedule(
            _notificationId(e.id, slot),
            _titleFor(e, spec),
            _bodyFor(e, spec),
            tz.TZDateTime.from(at, tz.local),
            _details(spec, eventId: e.id),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
            payload: e.id,
          );
        } catch (_) {}
      } catch (_) {}
      slot++;
    }
  }

  /// Shows a notification immediately ("notify me now").
  Future<void> showNow(String title, String body, {String? payload}) async {
    await init();
    try {
      await _plugin.show(
        payload != null
            ? _notificationId(payload, 5)
            : DateTime.now().millisecondsSinceEpoch ~/ 1000 % 2000000000,
        title,
        body,
        _details(null, eventId: payload, instant: true),
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> cancelAll() async {
    await init();
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }

  Future<void> rescheduleAll(List<CalendarEvent> events) async {
    await init();
    for (final e in events) {
      await schedule(e);
    }
  }

  /// How many reminders for [e] are still in the future.
  int upcomingCount(CalendarEvent e) {
    final now = DateTime.now();
    return specsFor(e)
        .map((s) => reminderTimeFor(e, s))
        .where((t) => t.isAfter(now))
        .length;
  }

  String _titleFor(CalendarEvent e, ReminderSpec spec) {
    final lead = _leadLabel(e, spec);
    return lead.isEmpty ? e.title : '${e.title} · $lead';
  }

  String _bodyFor(CalendarEvent e, ReminderSpec spec) {
    final when = e.allDay
        ? 'Due ${_fmt(e.dueDate)}'
        : 'Starts ${_fmtTime(e.startTime ?? e.dueDate)}';
    final where = (e.location == null || e.location!.isEmpty)
        ? ''
        : ' · ${e.location}';
    final notes = (e.description == null || e.description!.isEmpty)
        ? ''
        : '\n${e.description}';
    return '$when$where.$notes';
  }

  String _leadLabel(CalendarEvent e, ReminderSpec spec) {
    if (spec.minutesBefore == null) return '';
    final m = spec.minutesBefore!;
    if (m == 0) return 'now';
    if (m % 1440 == 0) {
      final d = m ~/ 1440;
      return d == 1 ? 'tomorrow' : 'in $d days';
    }
    if (m % 60 == 0) {
      final h = m ~/ 60;
      return h == 1 ? 'in 1 hour' : 'in $h hours';
    }
    return 'in $m min';
  }

  NotificationDetails _details(ReminderSpec? spec,
      {String? eventId, bool instant = false}) {
    final channel = instant ? channelAlerts : channelReminders;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channel,
        instant ? 'Instant alerts' : 'Event reminders',
        channelDescription: instant
            ? 'Notifications you ask the assistant to send right away'
            : 'Notifications before an event starts or is due',
        importance: instant ? Importance.max : Importance.high,
        priority: instant ? Priority.max : Priority.high,
        category: instant
            ? AndroidNotificationCategory.reminder
            : AndroidNotificationCategory.event,
        ticker: eventId == null ? null : 'Event reminder',
        styleInformation: const DefaultStyleInformation(true, true),
        autoCancel: true,
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
  }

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
