import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';
import '../models/reminder_spec.dart';
import 'calendar_repository.dart';
import 'reminder_scheduler.dart';
import 'tool_call_parser.dart';

class ToolExecutionResult {
  final List<CalendarEvent> savedEvents;

  /// Events changed/removed by update/delete/complete/snooze tools.
  /// Each carries [before] and [after] so the UI can show and undo the change.
  final List<EventChange> changes;

  /// A ready-to-show list produced by `list_events`.
  final String? listText;
  final List<List<Map<String, dynamic>>> pendingBatches;

  /// One human-readable line per action, e.g. "Updated “Physics exam” to 20 Oct".
  final List<String> notes;
  final String? error;

  ToolExecutionResult({
    this.savedEvents = const [],
    this.changes = const [],
    this.listText,
    this.pendingBatches = const [],
    this.notes = const [],
    this.error,
  });
}

class EventChange {
  final String type; // updated | deleted | restored | completed | snoozed
  final CalendarEvent? before;
  final CalendarEvent? after;
  final DateTime? scheduledAt;

  /// Short description shown in the chat, e.g. "Deleted “LeetCode review”".
  final String? label;

  EventChange({
    required this.type,
    this.before,
    this.after,
    this.scheduledAt,
    this.label,
  });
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
    final notes = <String>[];
    String? listText;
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
          final duplicate = await _findDuplicate(parsed);
          if (duplicate != null) {
            notes.add('Already on your calendar: “${duplicate.title}”.');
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
            remindersJson: parsed['remindersJson'],
            sourceType: sourceType,
            rawAiPayload: call.rawJson,
          );
          await reminders.schedule(e);
          saved.add(e);
          notes.add('Added “${e.title}” for ${_fmtDay(e.dueDate)}.');
          break;

        case 'create_events_batch':
          final events = call.arguments['events'];
          if (events is List && events.isNotEmpty) {
            pendingBatches.add(events
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList());
            notes.add('Found ${events.length} events — confirm them below.');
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
            notes.add(r.label ?? 'Event updated.');
          }
          break;

        case 'delete_event':
          final r = await _deleteEvent(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that event to delete. Try naming the exact title.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Event deleted.');
          }
          break;

        case 'restore_event':
          final r = await _restoreEvent(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that deleted event to restore.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Event restored.');
          }
          break;

        case 'complete_event':
          final r = await _completeEvent(call.arguments, done: true);
          if (r == null) {
            error ??= 'Couldn’t find that event to complete. Try naming the exact title.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Event completed.');
          }
          break;

        case 'uncomplete_event':
          final r = await _completeEvent(call.arguments, done: false);
          if (r == null) {
            error ??= 'Couldn’t find that completed event.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Event marked as active.');
          }
          break;

        case 'set_reminder':
          final r = await _setReminder(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t set that reminder. Try naming the exact event title.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Reminder set.');
          }
          break;

        case 'cancel_reminder':
          final r = await _cancelReminder(call.arguments);
          if (r == null) {
            error ??= 'Couldn’t find that event to clear its reminder.';
          } else {
            changes.add(r);
            notes.add(r.label ?? 'Reminder cleared.');
          }
          break;

        case 'notify_now':
          notes.add(await _notifyNow(call.arguments));
          break;

        case 'list_events':
          listText = await _listEvents(call.arguments);
          break;

        default:
          error ??= 'Unknown tool: ${call.name}';
      }
    }

    return ToolExecutionResult(
      savedEvents: saved,
      changes: changes,
      listText: listText,
      pendingBatches: pendingBatches,
      notes: notes,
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
      remindersJson: parsed['remindersJson'],
      sourceType: sourceType,
    );
    await reminders.schedule(e);
    return e;
  }

  // ---------------------------------------------------------------- update

  Future<EventChange?> _updateEvent(Map<String, dynamic> a) async {
    final existing = await _findEvent(a);
    if (existing == null) return null;

    final dueStr = (a['date'] ?? a['due_date'])?.toString();
    final due = dueStr == null ? null : _parseDate(dueStr);
    if (dueStr != null && due == null) return null;

    final day = due ?? existing.dueDate;
    final newAllDay = a['all_day'] == true
        ? true
        : (a['all_day'] == false ? false : existing.allDay);

    final hasStart = a.containsKey('start_time');
    final hasEnd = a.containsKey('end_time');
    final hasTimes = hasStart || hasEnd;

    DateTime? start = existing.startTime;
    DateTime? end = existing.endTime;

    if (hasStart) {
      start = _parseTime(a['start_time'], day);
      if (start == null && a['start_time'] != null) return null;
    }
    if (hasEnd) {
      end = _parseTime(a['end_time'], day);
      if (end == null && a['end_time'] != null) return null;
    }

    // A pure date change keeps the clock times but moves them to the new day.
    if (!hasTimes && due != null) {
      if (start != null) {
        start = DateTime(day.year, day.month, day.day, start.hour, start.minute);
      }
      if (end != null) {
        end = DateTime(day.year, day.month, day.day, end.hour, end.minute);
      }
    }

    if (!newAllDay) {
      // Turning all-day off with no time given: default to 9:00.
      if (start == null) {
        start = DateTime(day.year, day.month, day.day, 9, 0);
      }
      if (end != null && !end.isAfter(start)) {
        end = start.add(const Duration(hours: 1));
      }
    }

    final specUpdate = _reminderSpecUpdate(a);

    final updated = existing.copyWith(
      title: (a['title']?.toString().trim().isNotEmpty ?? false)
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
      reminderEnabled: a.containsKey('reminder')
          ? a['reminder'] != false
          : (specUpdate == null ? null : specUpdate.isNotEmpty),
      reminderAt: specUpdate == null
          ? const Value.absent()
          : Value(specUpdate
              .firstWhere((s) => s.at != null, orElse: () => const ReminderSpec())
              .at),
      remindersJson: specUpdate == null
          ? const Value.absent()
          : Value(specUpdate.isEmpty ? null : ReminderSpec.encode(specUpdate)),
      updatedAt: DateTime.now(),
    );

    await repo.update(updated);
    await reminders.schedule(updated);

    final newSpecs = reminders.specsFor(updated);
    final label = _specsLabel(newSpecs);
    return EventChange(
      type: 'updated',
      before: existing,
      after: updated,
      label: 'Updated “${updated.title}”'
          '${due != null ? ' to ${_fmtDay(updated.dueDate)}' : ''}'
          '${label.isEmpty ? '' : ' · $label'}.',
    );
  }

  // ---------------------------------------------------------------- delete

  Future<EventChange?> _deleteEvent(Map<String, dynamic> a) async {
    final e = await _findEvent(a);
    if (e == null) return null;
    await reminders.cancel(e.id);
    if (a['hard'] == true) {
      await repo.delete(e.id);
      return EventChange(
        type: 'deleted',
        before: e,
        label: 'Permanently deleted “${e.title}”.',
      );
    }
    final deleted = e.copyWith(status: 'deleted', updatedAt: DateTime.now());
    await repo.update(deleted);
    return EventChange(
      type: 'deleted',
      before: e,
      after: deleted,
      label: 'Deleted “${e.title}”.',
    );
  }

  Future<EventChange?> _restoreEvent(Map<String, dynamic> a) async {
    final e = await _findEvent(a, includeDeleted: true);
    if (e == null) return null;
    final restored = e.copyWith(status: 'active', updatedAt: DateTime.now());
    await repo.update(restored);
    await reminders.schedule(restored);
    return EventChange(
      type: 'restored',
      before: e,
      after: restored,
      label: 'Restored “${restored.title}”.',
    );
  }

  Future<EventChange?> _completeEvent(Map<String, dynamic> a,
      {required bool done}) async {
    final e = await _findEvent(a, includeCompleted: !done);
    if (e == null) return null;
    await reminders.cancel(e.id);
    final updated = e.copyWith(
        status: done ? 'completed' : 'active', updatedAt: DateTime.now());
    await repo.update(updated);
    if (!done) await reminders.schedule(updated);
    return EventChange(
      type: done ? 'completed' : 'restored',
      before: e,
      after: updated,
      label: done
          ? 'Completed “${updated.title}”.'
          : '“${updated.title}” is active again.',
    );
  }

  // -------------------------------------------------------------- reminders

  Future<EventChange?> _setReminder(Map<String, dynamic> a) async {
    final e = await _findEvent(a);
    if (e == null) return null;

    final add = a['add'] == true || a['append'] == true;
    final specs = <ReminderSpec>[
      if (add) ...reminders.specsFor(e),
      ..._specsFromArgs(a),
    ];
    final enabled = a.containsKey('enabled') ? a['enabled'] != false : true;

    if (enabled && specs.isEmpty) {
      // "remind me before X" with no offset → use the smart default.
      specs.addAll(reminders.specsFor(e));
    }
    if (enabled && specs.isEmpty) return null;

    final deduped = _dedupe(specs);
    final updated = e.copyWith(
      reminderEnabled: enabled,
      reminderAt: Value(deduped.isEmpty
          ? null
          : deduped.firstWhere((s) => s.at != null, orElse: () => const ReminderSpec()).at),
      remindersJson: Value(enabled ? ReminderSpec.encode(deduped) : null),
      updatedAt: DateTime.now(),
    );
    await repo.update(updated);
    await reminders.schedule(updated);

    final label = enabled ? _specsLabel(deduped) : 'reminder off';
    return EventChange(
      type: 'snoozed',
      before: e,
      after: updated,
      scheduledAt: updated.reminderAt,
      label: enabled
          ? 'Reminder for “${updated.title}” ${label.isEmpty ? 'set' : label}.'
          : 'Reminder for “${updated.title}” turned off.',
    );
  }

  Future<EventChange?> _cancelReminder(Map<String, dynamic> a) async {
    final e = await _findEvent(a);
    if (e == null) return null;
    final updated = e.copyWith(
      reminderEnabled: false,
      reminderAt: const Value(null),
      remindersJson: const Value(null),
      updatedAt: DateTime.now(),
    );
    await repo.update(updated);
    await reminders.cancel(updated.id);
    return EventChange(
      type: 'snoozed',
      before: e,
      after: updated,
      label: 'Reminders for “${updated.title}” turned off.',
    );
  }

  Future<String> _notifyNow(Map<String, dynamic> a) async {
    final title = (a['title'] ?? a['message'])?.toString().trim();
    final body = a['body']?.toString().trim();

    // Optionally attach the notification to an existing event.
    final target = await _findEvent({
      if (a['event_id'] != null) 'event_id': a['event_id'],
      if (a['query'] != null) 'query': a['query'],
    });

    final t = (title == null || title.isEmpty)
        ? (target?.title ?? 'Reminder')
        : title;
    final b = (body == null || body.isEmpty)
        ? (target != null
            ? '${target.allDay ? 'Due ${_fmtDay(target.dueDate)}' : 'Starts ${_fmtTime(target.startTime ?? target.dueDate)}'}'
            : 'This is your reminder from Donkey Calendar.')
        : body;

    await reminders.showNow(t, b, payload: target?.id);
    return 'Notification sent: “$t”.';
  }

  Future<String> _listEvents(Map<String, dynamic> a) async {
    final all = await repo.db.select(repo.db.calendarEvents).get();
    final includeDone = a['include_completed'] == true;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final query = (a['query'] ?? a['title'])?.toString().trim().toLowerCase();

    final range = (a['range'] ?? 'upcoming').toString().toLowerCase();
    final DateTime start;
    final DateTime end;
    switch (range) {
      case 'today':
        start = today;
        end = today.add(const Duration(days: 1));
        break;
      case 'tomorrow':
        start = today.add(const Duration(days: 1));
        end = today.add(const Duration(days: 2));
        break;
      case 'week':
        start = today;
        end = today.add(const Duration(days: 7));
        break;
      case 'all':
        start = DateTime(2000);
        end = DateTime(2100);
        break;
      default: // upcoming
        start = today;
        end = DateTime(2100);
    }

    var events = all.where((e) {
      if (e.status == 'deleted') return false;
      if (!includeDone && e.status != 'active') return false;
      final d = DateTime(e.dueDate.year, e.dueDate.month, e.dueDate.day);
      if (d.isBefore(start) || !d.isBefore(end)) return false;
      if (query != null && query.isNotEmpty && !e.title.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList()
      ..sort((x, y) => x.dueDate.compareTo(y.dueDate));

    if (events.isEmpty) {
      return range == 'today'
          ? 'Nothing on your calendar today.'
          : 'No events found.';
    }

    final buffer = StringBuffer();
    final label = switch (range) {
      'today' => 'Today',
      'tomorrow' => 'Tomorrow',
      'week' => 'Next 7 days',
      'all' => 'All events',
      _ => 'Upcoming',
    };
    buffer.writeln('**$label** (${events.length})');
    for (final e in events.take(40)) {
      final when = e.allDay || e.startTime == null
          ? _fmtDay(e.dueDate)
          : '${_fmtDay(e.dueDate)} · ${_fmtTime(e.startTime!)}';
      final done = e.status == 'completed' ? ' ✓' : '';
      final cat = (e.category == null || e.category!.isEmpty) ? '' : ' · ${e.category}';
      buffer.writeln('- **${e.title}**$done — $when$cat');
    }
    return buffer.toString().trim();
  }

  // ----------------------------------------------------------------- helpers

  DateTime? _parseDate(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final d = DateTime.tryParse(t);
    if (d == null) return null;
    return DateTime(d.year, d.month, d.day);
  }

  /// Accepts "10:00", "10am", "10:30 pm", "9", "09:15:00".
  DateTime? _parseTime(dynamic v, DateTime day) {
    if (v == null) return null;
    final s = v.toString().trim().toLowerCase();
    if (s.isEmpty || s == 'null') return null;
    final m = RegExp(r'^(\d{1,2})(?::(\d{2}))?(?::\d{2})?\s*(am|pm)?')
        .firstMatch(s);
    if (m == null) return null;
    var hour = int.parse(m.group(1)!);
    final minute = int.parse(m.group(2) ?? '0');
    final meridiem = m.group(3);
    if (meridiem == 'pm' && hour < 12) hour += 12;
    if (meridiem == 'am' && hour == 12) hour = 0;
    if (hour > 23 || minute > 59) return null;
    return DateTime(day.year, day.month, day.day, hour, minute);
  }

  /// Resolves the target event from an AI argument map.
  /// Supports `event_id`, or fuzzy `query`/`title` matching (exact → contains
  /// → token overlap), optionally narrowed by `date`.
  Future<CalendarEvent?> _findEvent(Map<String, dynamic> a,
      {bool includeCompleted = false, bool includeDeleted = false}) async {
    final id = a['event_id']?.toString();
    final all = await repo.db.select(repo.db.calendarEvents).get();

    if (id != null && id.isNotEmpty) {
      for (final e in all) {
        if (e.id == id) return e;
      }
      // Some models truncate the uuid; accept a unique prefix.
      final prefixed = all.where((e) => e.id.startsWith(id)).toList();
      if (prefixed.length == 1) return prefixed.first;
    }

    final pool = all.where((e) {
      if (!includeDeleted && e.status == 'deleted') return false;
      if (!includeCompleted && e.status == 'completed') return false;
      return true;
    }).toList();

    final query = (a['query'] ?? a['title'])?.toString().trim().toLowerCase();
    if (query == null || query.isEmpty) return null;

    var candidates = pool;
    final dateStr = a['date']?.toString();
    final date = dateStr == null ? null : _parseDate(dateStr);
    if (date != null) {
      final sameDay = candidates.where((e) {
        final d = e.dueDate;
        return d.year == date.year && d.month == date.month && d.day == date.day;
      }).toList();
      if (sameDay.isNotEmpty) candidates = sameDay;
    }

    final exact =
        candidates.where((e) => e.title.toLowerCase() == query).toList();
    if (exact.isNotEmpty) return _bestMatch(exact);

    final contains = candidates
        .where((e) =>
            e.title.toLowerCase().contains(query) ||
            query.contains(e.title.toLowerCase()))
        .toList();
    if (contains.isNotEmpty) return _bestMatch(contains);

    // Token overlap fallback: "leetcode review" -> "LeetCode problems review".
    final tokens = query
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length > 2)
        .toList();
    if (tokens.isEmpty) return null;
    var bestScore = 0;
    final scored = <CalendarEvent>[];
    for (final e in candidates) {
      final t = e.title.toLowerCase();
      final score = tokens.where(t.contains).length;
      if (score > bestScore) {
        bestScore = score;
        scored
          ..clear()
          ..add(e);
      } else if (score == bestScore && score > 0) {
        scored.add(e);
      }
    }
    return scored.isEmpty ? null : _bestMatch(scored);
  }

  /// Prefers the event closest to today so a stale duplicate never wins.
  CalendarEvent _bestMatch(List<CalendarEvent> list) {
    if (list.length == 1) return list.first;
    final now = DateTime.now();
    list.sort((a, b) {
      final da = a.dueDate.difference(now).inDays.abs();
      final db = b.dueDate.difference(now).inDays.abs();
      if (da != db) return da.compareTo(db);
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list.first;
  }

  Future<CalendarEvent?> _findDuplicate(Map<String, dynamic> parsed) async {
    final all = await repo.getAll();
    for (final e in all) {
      final sameDay = e.dueDate.year == parsed['dueDate'].year &&
          e.dueDate.month == parsed['dueDate'].month &&
          e.dueDate.day == parsed['dueDate'].day;
      if (!sameDay) continue;
      if (e.title.toLowerCase() !=
          parsed['title'].toString().toLowerCase()) {
        continue;
      }
      final sameTime = (e.startTime == null && parsed['startTime'] == null) ||
          (e.startTime != null &&
              parsed['startTime'] != null &&
              e.startTime!.hour == parsed['startTime'].hour &&
              e.startTime!.minute == parsed['startTime'].minute);
      if (sameTime) return e;
    }
    return null;
  }

  // ----------------------------------------------------------------- parse

  Map<String, dynamic>? _parseEventArgs(Map<String, dynamic> a,
      {bool defaultReminder = true}) {
    final title = a['title']?.toString().trim();
    final dateStr = (a['date'] ?? a['due_date'])?.toString().trim();
    if (title == null || title.isEmpty || dateStr == null || dateStr.isEmpty) {
      return null;
    }
    final due = _parseDate(dateStr);
    if (due == null) return null;

    final start = _parseTime(a['start_time'], due);
    final end = _parseTime(a['end_time'], due);
    final allDay =
        a['all_day'] == true || (a['all_day'] != false && start == null);
    final specs = _specsFromArgs(a);

    return {
      'title': title,
      'dueDate': due,
      'startTime': allDay ? null : (start ?? DateTime(due.year, due.month, due.day, 9)),
      'endTime': allDay ? null : end,
      'allDay': allDay,
      'location': _clean(a['location']),
      'course': _clean(a['course']),
      'category': _category(a['category']),
      'notes': _clean(a['notes'] ?? a['description']),
      'reminder': a.containsKey('reminder') ? a['reminder'] != false : defaultReminder,
      'reminderAt': specs.firstWhere((s) => s.at != null,
              orElse: () => const ReminderSpec())
          .at,
      'remindersJson': specs.isEmpty ? null : ReminderSpec.encode(specs),
    };
  }

  /// Reads reminder rules from any of the supported argument shapes.
  List<ReminderSpec> _specsFromArgs(Map<String, dynamic> a) {
    final specs = <ReminderSpec>[];

    void addMinutes(dynamic v) {
      final n = v is num ? v.toInt() : int.tryParse('$v');
      if (n != null && n >= 0) specs.add(ReminderSpec(minutesBefore: n));
    }

    addMinutes(a['reminder_minutes_before']);
    addMinutes(a['minutes_before']);
    if (a['hours_before'] != null) {
      final n = a['hours_before'] is num
          ? (a['hours_before'] as num).toInt()
          : int.tryParse('${a['hours_before']}');
      if (n != null && n >= 0) specs.add(ReminderSpec(minutesBefore: n * 60));
    }
    if (a['days_before'] != null) {
      final n = a['days_before'] is num
          ? (a['days_before'] as num).toInt()
          : int.tryParse('${a['days_before']}');
      if (n != null && n >= 0) {
        specs.add(ReminderSpec(minutesBefore: n * 1440));
      }
    }

    for (final key in ['reminder_at', 'at', 'remind_at']) {
      final v = a[key];
      if (v == null) continue;
      final d = DateTime.tryParse(v.toString());
      if (d != null) specs.add(ReminderSpec(at: d));
    }

    final list = a['reminders'];
    if (list is List) {
      for (final item in list) {
        if (item is Map) {
          final s = ReminderSpec.fromJson(Map<String, dynamic>.from(item));
          if (s.isValid) specs.add(s);
        } else {
          addMinutes(item);
        }
      }
    }

    return _dedupe(specs);
  }

  List<ReminderSpec> _dedupe(List<ReminderSpec> specs) {
    final seen = <String>{};
    final out = <ReminderSpec>[];
    for (final s in specs) {
      final key = s.at?.toIso8601String() ?? 'm${s.minutesBefore}';
      if (seen.add(key)) out.add(s);
    }
    // Keep at most 5 rules per event (matches the scheduler's slots).
    return out.take(5).toList();
  }

  /// Specs when the update carries reminder args, else null (leave as-is).
  /// An empty list means "clear all reminders".
  List<ReminderSpec>? _reminderSpecUpdate(Map<String, dynamic> a) {
    if (a['clear_reminder'] == true) return const [];
    final specs = _specsFromArgs(a);
    return specs.isEmpty ? null : specs;
  }

  String _specsLabel(List<ReminderSpec> specs) {
    if (specs.isEmpty) return '';
    return specs.map((s) => s.label).join(', ');
  }

  /// Returns a Value only when the key is present (so tools can null fields).
  Value<String?> _optString(Map<String, dynamic> a, String key) {
    if (!a.containsKey(key)) return const Value.absent();
    final s = _clean(a[key]);
    return Value(s);
  }

  Value<String?> _optCategory(dynamic v) {
    if (v == null) return const Value.absent();
    return Value(_category(v));
  }

  String? _clean(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty || s == 'null' ? null : s;
  }

  String _category(dynamic v) {
    const valid = {
      'academic', 'coding', 'exam', 'assignment', 'personal', 'other'
    };
    final c = v?.toString().toLowerCase().trim() ?? '';
    return valid.contains(c) ? c : 'other';
  }

  String _fmtDay(DateTime d) =>
      '${_month(d.month)} ${d.day}${d.year != DateTime.now().year ? ', ${d.year}' : ''}';

  String _fmtTime(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    return '$h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  String _month(int m) => const [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m - 1];
}
