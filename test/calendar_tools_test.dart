import 'package:donkey_calendar/db/app_database.dart';
import 'package:donkey_calendar/models/reminder_spec.dart';
import 'package:donkey_calendar/services/calendar_repository.dart';
import 'package:donkey_calendar/services/calendar_tool_executor.dart';
import 'package:donkey_calendar/services/reminder_scheduler.dart';
import 'package:donkey_calendar/services/tool_call_parser.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// ReminderScheduler without platform channels for tests.
class _NoopReminders extends ReminderScheduler {
  final shownNow = <String>[];
  @override
  Future<void> schedule(CalendarEvent e) async {}
  @override
  Future<void> cancel(String eventId) async {}
  @override
  Future<void> rescheduleAll(List<CalendarEvent> events) async {}
  @override
  Future<void> showNow(String title, String body, {String? payload}) async {
    shownNow.add('$title|$body');
  }
}

void main() {
  late AppDatabase db;
  late CalendarRepository repo;
  late _NoopReminders reminders;
  late CalendarToolExecutor executor;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = CalendarRepository(db);
    reminders = _NoopReminders();
    executor = CalendarToolExecutor(repo: repo, reminders: reminders);
  });

  tearDown(() => db.close());

  ToolCall call(String json) => ToolCallParser()
      .parse('<tool_call>$json</tool_call>')
      .calls
      .first;

  Future<CalendarEvent> seed({
    String title = 'Physics exam',
    DateTime? day,
    DateTime? start,
  }) =>
      repo.create(
        title: title,
        dueDate: day ?? DateTime(2026, 10, 14),
        startTime: start,
        allDay: start == null,
        category: 'exam',
      );

  group('update_event', () {
    test('moves the date and keeps the time of day', () async {
      final e = await seed(start: DateTime(2026, 10, 14, 10, 0));
      final res = await executor.execute([
        call('{"name": "update_event", "arguments": '
            '{"query": "Physics exam", "date": "2026-10-20"}}'),
      ]);
      expect(res.error, isNull);
      expect(res.changes.single.type, 'updated');
      final updated = (await repo.getById(e.id))!;
      expect(updated.dueDate, DateTime(2026, 10, 20));
      expect(updated.startTime, DateTime(2026, 10, 20, 10, 0));
      expect(updated.allDay, isFalse);
    });

    test('updates title, time and category by id', () async {
      final e = await seed();
      final res = await executor.execute([
        call('{"name": "update_event", "arguments": {"event_id": "${e.id}", '
            '"title": "Physics final", "start_time": "14:30", "all_day": false, '
            '"category": "exam"}}'),
      ]);
      expect(res.error, isNull);
      final updated = (await repo.getById(e.id))!;
      expect(updated.title, 'Physics final');
      expect(updated.startTime, DateTime(2026, 10, 14, 14, 30));
      expect(updated.allDay, isFalse);
    });

    test('switching to all-day clears the times', () async {
      final e = await seed(start: DateTime(2026, 10, 14, 10, 0));
      await executor.execute([
        call('{"name": "update_event", "arguments": {"event_id": "${e.id}", '
            '"all_day": true}}'),
      ]);
      final updated = (await repo.getById(e.id))!;
      expect(updated.allDay, isTrue);
      expect(updated.startTime, isNull);
    });

    test('missing event reports a friendly error', () async {
      final res = await executor.execute([
        call('{"name": "update_event", "arguments": '
            '{"query": "nothing like this", "date": "2026-10-20"}}'),
      ]);
      expect(res.error, isNotNull);
      expect(res.changes, isEmpty);
    });
  });

  group('delete / restore', () {
    test('soft delete hides the event, restore brings it back', () async {
      final e = await seed();
      final del = await executor.execute([
        call('{"name": "delete_event", "arguments": {"query": "Physics exam"}}'),
      ]);
      expect(del.changes.single.type, 'deleted');
      expect(await repo.getAll(), isEmpty);
      expect((await repo.getById(e.id))!.status, 'deleted');

      final restore = await executor.execute([
        call('{"name": "restore_event", "arguments": '
            '{"query": "Physics exam"}}'),
      ]);
      expect(restore.changes.single.type, 'restored');
      expect((await repo.getAll()).single.id, e.id);
    });

    test('hard delete removes the row entirely', () async {
      final e = await seed();
      await executor.execute([
        call('{"name": "delete_event", "arguments": '
            '{"event_id": "${e.id}", "hard": true}}'),
      ]);
      expect(await repo.getById(e.id), isNull);
    });
  });

  group('reminders', () {
    test('set_reminder stores a relative rule', () async {
      final e = await seed(start: DateTime(2026, 10, 14, 10, 0));
      final res = await executor.execute([
        call('{"name": "set_reminder", "arguments": '
            '{"query": "Physics exam", "hours_before": 2}}'),
      ]);
      expect(res.error, isNull);
      final updated = (await repo.getById(e.id))!;
      final specs = ReminderSpec.decode(updated.remindersJson);
      expect(specs.single.minutesBefore, 120);
      expect(updated.reminderEnabled, isTrue);
    });

    test('add:true appends a second reminder', () async {
      final e = await seed(start: DateTime(2026, 10, 14, 10, 0));
      await executor.execute([
        call('{"name": "set_reminder", "arguments": '
            '{"event_id": "${e.id}", "minutes_before": 60}}'),
      ]);
      await executor.execute([
        call('{"name": "set_reminder", "arguments": '
            '{"event_id": "${e.id}", "days_before": 1, "add": true}}'),
      ]);
      final specs =
          ReminderSpec.decode((await repo.getById(e.id))!.remindersJson);
      expect(specs.length, 2);
      expect(specs.map((s) => s.minutesBefore).toSet(), {60, 1440});
    });

    test('cancel_reminder turns reminders off', () async {
      final e = await seed();
      await executor.execute([
        call('{"name": "set_reminder", "arguments": '
            '{"event_id": "${e.id}", "minutes_before": 30}}'),
      ]);
      await executor.execute([
        call('{"name": "cancel_reminder", "arguments": {"event_id": "${e.id}"}}'),
      ]);
      final updated = (await repo.getById(e.id))!;
      expect(updated.reminderEnabled, isFalse);
      expect(updated.remindersJson, isNull);
    });

    test('reminder times are computed from the event start', () {
      final e = CalendarEvent(
        id: 'x',
        title: 'T',
        dueDate: DateTime(2026, 10, 14),
        allDay: false,
        startTime: DateTime(2026, 10, 14, 10, 0),
        endTime: null,
        reminderEnabled: true,
        reminderAt: null,
        remindersJson: null,
        category: null,
        description: null,
        course: null,
        location: null,
        sourceType: 'manual',
        sourceMessageId: null,
        rawAiPayload: null,
        status: 'active',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      expect(
        reminders.reminderTimeFor(e, const ReminderSpec(minutesBefore: 120)),
        DateTime(2026, 10, 14, 8, 0),
      );
      expect(
        reminders.reminderTimeFor(e, const ReminderSpec(minutesBefore: 1440)),
        DateTime(2026, 10, 13, 10, 0),
      );
    });

    test('notify_now fires an immediate notification', () async {
      final res = await executor.execute([
        call('{"name": "notify_now", "arguments": '
            '{"title": "Study time", "body": "Open the app"}}'),
      ]);
      expect(res.error, isNull);
      expect(reminders.shownNow.single, 'Study time|Open the app');
    });
  });

  group('list_events', () {
    test('lists upcoming events as markdown', () async {
      final future = DateTime.now().add(const Duration(days: 3));
      await repo.create(title: 'Math exam', dueDate: future, category: 'exam');
      await repo.create(
          title: 'Old thing',
          dueDate: DateTime.now().subtract(const Duration(days: 30)));
      final res = await executor.execute([
        call('{"name": "list_events", "arguments": {"range": "upcoming"}}'),
      ]);
      expect(res.listText, contains('Math exam'));
      expect(res.listText, isNot(contains('Old thing')));
    });

    test('today with nothing returns a friendly line', () async {
      final res = await executor.execute([
        call('{"name": "list_events", "arguments": {"range": "today"}}'),
      ]);
      expect(res.listText, 'Nothing on your calendar today.');
    });
  });

  test('duplicate create is not added twice', () async {
    await seed();
    final res = await executor.execute([
      call('{"name": "create_event", "arguments": '
          '{"title": "Physics exam", "date": "2026-10-14", "category": "exam"}}'),
    ]);
    expect(res.savedEvents, isEmpty);
    expect(res.notes.single, contains('Already on your calendar'));
    expect((await repo.getAll()).length, 1);
  });
}
