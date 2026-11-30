import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import 'calendar_repository.dart';
import 'reminder_scheduler.dart';
import 'tool_call_parser.dart';

class ToolExecutionResult {
  final List<CalendarEvent> savedEvents;

  /// Events changed/removed by update/delete/complete/snooze tools.
  /// Each carries [before] and [after] so the UI can show and undo the change.
  final List<EventChange> changes;
  final List<List<Map<String, dynamic>>> pendingBatches;
  final String? error;

  ToolExecutionResult({
    this.savedEvents = const [],
    this.changes = const [],
    this.pendingBatches = const [],
    this.error,
  });
}

class EventChange {
  final String type; // updated | deleted | completed | snoozed
  final CalendarEvent? before;
  final CalendarEvent? after;
  final DateTime? scheduledAt;

  EventChange({required this.type, this.before, this.after, this.scheduledAt});
}

class CalendarToolExecutor {
  final CalendarRepository repo;
  final ReminderScheduler reminders;

  CalendarToolExecutor({required this.repo, required this.reminders});

  Future<ToolExecutionResult> execute(List<ToolCall> calls,
      {String sourceType = 'chat_text', bool defaultReminder = true}) async {
    final saved = <CalendarEvent>[];
    final changes = <EventChange>[];
    final pendingBatches = <List<Map<String, dynamic>>>[];
    String? error;

    for (final call in calls) {
      switch (call.name) {
        case 'create_event':
          final parsed = _parseEventArgs(call.arguments,
              defaultReminder: defaultReminder);
          if (parsed == null) {
            error ??= _dateError;
            break;
          }
          final e = await repo.create(
            title: parsed['title'],
            dueDate: parsed['dueDate'],
            startTime: parsed['startTime'],
            endTime: parsed['endTime'],
            allDay: parsed['allDay'],
            location: parsed['location'],
            course: parsed['course'],
            category: parsed['category'],
            notes: parsed['notes'],
            reminderEnabled: parsed['reminder'],
            reminderAt: parsed['reminderAt'],
            sourceType: sourceType,
            rawAiPayload: call.rawJson,
          );
          await reminders.schedule(e);
          saved.add(e);
          break;
        case 'create_events_batch':
          final events = call.arguments['events'];
          if (events is List && events.isNotEmpty) {
            pendingBatches.add(events
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList());
          } else {
            error ??= 'No events found in the AI response.';
          }
          break;
        case 'update_event':
          final r = await _updateEvent(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that event to edit. Try naming the exact title.';
          } else {
            changes.add(r);
          }
          break;
        case 'delete_event':
          final r = await _deleteEvent(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that event to delete. Try naming the exact title.';
          } else {
            changes.add(r);
          }
          break;
        case 'complete_event':
          final r = await _completeEvent(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that event to complete. Try naming the exact title.';
          } else {
            changes.add(r);
          }
          break;
        case 'set_reminder':
          final r = await _setReminder(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t set that reminder. Try naming the exact event title.';
          } else {
            changes.add(r);
          }
          break;
        case 'list_events':
          // Handled inline in chat so the model sees the list; nothing to store.
          break;
        default:
          error ??= 'Unknown tool: ${call.name}';
      }
    }

    return ToolExecutionResult(
      savedEvents: saved,
      changes: changes,
      pendingBatches: pendingBatches,
      error: error,
    );
  }

  static const _dateError =
      'Couldn’t understand that date. Try: “Math exam on 14 Oct at 10am”.';

  Future<CalendarEvent?> confirmBatchEvent(Map<String, dynamic> args,
      {String sourceType = 'chat_image', bool defaultReminder = true}) async {
    final parsed = _parseEventArgs(args, defaultReminder: defaultReminder);
    if (parsed == null) return null;
    final e = await repo.create(
      title: parsed['title'],
      dueDate: parsed['dueDate'],
      startTime: parsed['startTime'],
      endTime: parsed['endTime'],
      allDay: parsed['allDay'],
      location: parsed['location'],
      course: parsed['course'],
      category: parsed['category'],
      notes: parsed['notes'],
      reminderEnabled: parsed['reminder'],
      reminderAt: parsed['reminderAt'],
      sourceType: sourceType,
    );
    await reminders.schedule(e);
    return e;
  }

  // ---------------------------------------------------------------- update

  Future<EventChange?> _updateEvent(Map<String, dynamic> a) async {
    final existing = await _findEvent(a);
    if (existing == null) return null;

    final dueStr = a['date']?.toString();
    final due = dueStr == null ? null : DateTime.tryParse(dueStr);
    if (dueStr != null && due == null) return null;

    final allDayFlag = a['all_day'] == true;
    DateTime? time(dynamic v, DateTime fallbackDay) {
      if (v == null || v.toString().isEmpty || v.toString() == 'null') {
        return null;
      }
      final t = v.toString();
      final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(t);
      if (m == null) return null;
      return DateTime(fallbackDay.year, fallbackDay.month, fallbackDay.day,
          int.parse(m.group(1)!), int.parse(m.group(2)!));
    }

    final day = due ?? existing.dueDate;
    final newAllDay = a['all_day'] == false ? false
        : (a['all_day'] == true ? true : existing.allDay);
    final dayChanged = due != null;
    final hasTimes = a.containsKey('start_time') || a.containsKey('end_time');

    final start = hasTimes
        ? time(a['start_time'], day)
        : (dayChanged && existing.startTime != null
            ? DateTime(day.year, day.month, day.day, existing.startTime!.hour,
                existing.startTime!.minute)
            : existing.startTime);
    final end = hasTimes
        ? time(a['end_time'], day)
        : (dayChanged && existing.endTime != null
            ? DateTime(day.year, day.month, day.day, existing.endTime!.hour,
                existing.endTime!.minute)
            : existing.endTime);

    final updated = existing.copyWith(
      title: a['title']?.toString().trim().isNotEmpty == true
          ? a['title'].toString().trim()
          : null,
      dueDate: due,
      startTime: Value(newAllDay ? null : start),
      endTime: Value(newAllDay ? null : end),
      allDay: newAllDay,
      location: _optString(a, 'location'),
      course: _optString(a, 'course'),
      category: _optCategory(a['category']),
      description: _optString(a, 'notes'),
      reminderEnabled: a.containsKey('reminder') ? a['reminder'] != false : null,
      reminderAt: _optDate(a['reminder_at']),
      updatedAt: DateTime.now(),
    );

    await repo.update(updated);
    await reminders.cancel(updated.id);
    await reminders.schedule(updated);
    return EventChange(type: 'updated', before: existing, after: updated);
  }

  // ---------------------------------------------------------------- delete

  Future<EventChange?> _deleteEvent(Map<String, dynamic> a) async {
    final e = await _findEvent(a);
    if (e == null) return null;
    await reminders.cancel(e.id);
    if (a['hard'] == true) {
      await repo.delete(e.id);
    } else {
      await repo.update(e.copyWith(status: 'deleted', updatedAt: DateTime.now()));
    }
    return EventChange(type: 'deleted', before: e);
  }

  Future<EventChange?> _completeEvent(Map<String, dynamic> a) async {
    final e = await _findEvent(a, includeCompleted: true);
    if (e == null) return null;
    await reminders.cancel(e.id);
    final done = e.copyWith(status: 'completed', updatedAt: DateTime.now());
    await repo.update(done);
    return EventChange(type: 'completed', before: e, after: done);
  }

  // -------------------------------------------------------------- reminder

  Future<EventChange?> _setReminder(Map<String, dynamic> a) async {
    final e = await _findEvent(a);
    if (e == null) return null;

    DateTime? at = _optDate(a['reminder_at']);
    if (at == null) {
      final minutes = a['minutes_before'];
      final n = minutes is num ? minutes.toInt() : int.tryParse('$minutes');
      if (n != null) {
        final base = (e.allDay || e.startTime == null)
            ? DateTime(e.dueDate.year, e.dueDate.month, e.dueDate.day, 9)
            : e.startTime!;
        at = base.subtract(Duration(minutes: n));
      }
    }
    final enabled = a.containsKey('enabled') ? a['enabled'] != false : true;
    if (enabled && at == null) return null; // no target time understood

    final updated = e.copyWith(
      reminderEnabled: enabled,
      reminderAt: Value(enabled ? at : null),
      updatedAt: DateTime.now(),
    );
    await repo.update(updated);
    await reminders.cancel(updated.id);
    if (enabled) await reminders.schedule(updated);
    return EventChange(
        type: 'snoozed', before: e, after: updated, scheduledAt: at);
  }

  /// Resolves the target event from an AI argument map.
  /// Supports `event_id`, or fuzzy `query`/`title` matching (exact → contains,
  /// optionally narrowed by `date`).
  Future<CalendarEvent?> _findEvent(Map<String, dynamic> a,
      {bool includeCompleted = false}) async {
    final id = a['event_id']?.toString();
    final all = await repo.db.select(repo.db.calendarEvents).get();
    final pool = all.where((e) {
      if (e.status == 'deleted') return false;
      if (!includeCompleted && e.status == 'completed') return false;
      return true;
    }).toList();
    if (id != null && id.isNotEmpty) {
      for (final e in pool) {
        if (e.id == id) return e;
      }
      return null;
    }

    final query = (a['query'] ?? a['title'])?.toString().trim().toLowerCase();
    if (query == null || query.isEmpty) return null;

    var candidates = pool;
    final dateStr = a['date']?.toString();
    final date = dateStr == null ? null : DateTime.tryParse(dateStr);
    if (date != null) {
      final sameDay = candidates.where((e) =>
          e.dueDate.year == date.year &&
          e.dueDate.month == date.month &&
          e.dueDate.day == date.day).toList();
      if (sameDay.isNotEmpty) candidates = sameDay;
    }

    final exact = candidates
        .where((e) => e.title.toLowerCase() == query)
        .toList();
    if (exact.isNotEmpty) return _mostRecent(exact);

    final contains = candidates
        .where((e) =>
            e.title.toLowerCase().contains(query) ||
            query.contains(e.title.toLowerCase()))
        .toList();
    if (contains.isNotEmpty) return _mostRecent(contains);

    // Token overlap fallback: "leetcode review" -> "LeetCode problems review".
    final tokens = query.split(RegExp(r'\s+')).where((t) => t.length > 2);
    CalendarEvent? best;
    var bestScore = 0;
    for (final e in candidates) {
      final t = e.title.toLowerCase();
      final score = tokens.where(t.contains).length;
      if (score > bestScore) {
        bestScore = score;
        best = e;
      }
    }
    return bestScore > 0 ? best : null;
  }

  CalendarEvent _mostRecent(List<CalendarEvent> list) {
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list.first;
  }

  // ----------------------------------------------------------------- parse

  Map<String, dynamic>? _parseEventArgs(Map<String, dynamic> a,
      {bool defaultReminder = true}) {
    final title = a['title']?.toString().trim();
    final dateStr = (a['date'] ?? a['due_date'])?.toString().trim();
    if (title == null || title.isEmpty || dateStr == null) return null;
    final due = DateTime.tryParse(dateStr);
    if (due == null) return null;

    DateTime? parseTime(dynamic v) {
      if (v == null || v.toString() == 'null' || v.toString().isEmpty) {
        return null;
      }
      final t = v.toString();
      final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(t);
      if (m == null) return null;
      return DateTime(due.year, due.month, due.day, int.parse(m.group(1)!),
          int.parse(m.group(2)!));
    }

    final start = parseTime(a['start_time']);
    final end = parseTime(a['end_time']);
    final allDay = a['all_day'] == true || (a['all_day'] != false && start == null);

    return {
      'title': title,
      'dueDate': DateTime(due.year, due.month, due.day),
      'startTime': allDay ? null : (start ?? due),
      'endTime': end,
      'allDay': allDay,
      'location': _optString(a, 'location'),
      'course': _optString(a, 'course'),
      'category': _category(a['category']),
      'notes': _optString(a, 'notes'),
      'reminder':
          a.containsKey('reminder') ? a['reminder'] != false : defaultReminder,
      'reminderAt': _optDate(a['reminder_at']),
    };
  }

  /// Returns a Value only when the key is present (so tools can null fields).
  Value<String?> _optString(Map<String, dynamic> a, String key) {
    if (!a.containsKey(key)) return const Value.absent();
    final v = a[key];
    if (v == null) return const Value(null);
    final s = v.toString().trim();
    return Value(s.isEmpty || s == 'null' ? null : s);
  }

  Value<String?> _optCategory(dynamic v) {
    if (v == null) return const Value.absent();
    return Value(_category(v));
  }

  Value<DateTime?> _optDate(dynamic v) {
    if (v == null) return const Value.absent();
    final d = DateTime.tryParse(v.toString());
    return Value(d);
  }

  String _category(dynamic v) {
    const valid = {'academic', 'coding', 'exam', 'assignment', 'personal', 'other'};
    final c = v?.toString().toLowerCase().trim() ?? '';
    return valid.contains(c) ? c : 'other';
  }
}

/// Minimal local re-export so callers don't need to import drift.
class Value<T> {
  final bool present;
  final T value;
  const Value(this.value) : present = true;
  const Value.absent()
      : present = false,
        value = null as T;
}
