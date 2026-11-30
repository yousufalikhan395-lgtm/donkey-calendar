import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/app_database.dart';
import '../models/reminder_spec.dart';
import '../services/calendar_repository.dart';
import '../services/reminder_scheduler.dart';
import '../theme.dart';

class EventEditScreen extends StatefulWidget {
  final CalendarEvent? event;
  final CalendarRepository repo;
  final ReminderScheduler reminders;

  const EventEditScreen({super.key, this.event, required this.repo, required this.reminders});

  @override
  State<EventEditScreen> createState() => _EventEditScreenState();
}

class _EventEditScreenState extends State<EventEditScreen> {
  late final TextEditingController _title;
  late final TextEditingController _location;
  late final TextEditingController _course;
  late final TextEditingController _notes;
  late DateTime _date;
  late bool _allDay;
  TimeOfDay? _start;
  TimeOfDay? _end;
  late bool _reminder;
  late List<ReminderSpec> _specs;
  late String _category;
  bool _saving = false;

  bool get _isEdit => widget.event != null;

  @override
  void initState() {
    super.initState();
    final e = widget.event;
    _title = TextEditingController(text: e?.title ?? '');
    _location = TextEditingController(text: e?.location ?? '');
    _course = TextEditingController(text: e?.course ?? '');
    _notes = TextEditingController(text: e?.description ?? '');
    _date = e?.dueDate ?? DateTime.now();
    _allDay = e?.allDay ?? true;
    _start = e?.startTime != null ? TimeOfDay.fromDateTime(e!.startTime!) : null;
    _end = e?.endTime != null ? TimeOfDay.fromDateTime(e!.endTime!) : null;
    _reminder = e?.reminderEnabled ?? true;
    _specs = e == null
        ? <ReminderSpec>[]
        : (ReminderSpec.decode(e.remindersJson).isNotEmpty
            ? ReminderSpec.decode(e.remindersJson)
            : (e.reminderAt != null
                ? [ReminderSpec(at: e.reminderAt)]
                : <ReminderSpec>[]));
    _category = CategoryStyle.normalize(e?.category);
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _course.dispose();
    _notes.dispose();
    super.dispose();
  }

  DateTime? _combine(TimeOfDay? t) =>
      t == null ? null : DateTime(_date.year, _date.month, _date.day, t.hour, t.minute);

  String? _clean(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      _toast('Give the event a title first');
      return;
    }
    if (!mounted) return;
    setState(() => _saving = true);
    // When not all-day, default a missing start to 9:00 so the event stays timed.
    final start = _allDay
        ? null
        : (_combine(_start) ?? DateTime(_date.year, _date.month, _date.day, 9, 0));
    final end = _allDay ? null : _combine(_end);
    final date = DateTime(_date.year, _date.month, _date.day);
    final specs = _reminder
        ? (_specs.isEmpty
            ? <ReminderSpec>[
                _allDay ? ReminderSpec.allDayDefault : ReminderSpec.timedDefault
              ]
            : _specs)
        : <ReminderSpec>[];
    final reminderAt =
        specs.firstWhere((s) => s.at != null, orElse: () => const ReminderSpec()).at;
    try {
      if (_isEdit) {
        final updated = await widget.repo.updateEvent(
          widget.event!.id,
          title: _title.text.trim(),
          dueDate: date,
          startTime: start,
          endTime: end,
          allDay: _allDay,
          clearTimes: _allDay,
          location: _clean(_location),
          course: _clean(_course),
          category: _category,
          notes: _clean(_notes),
          reminderEnabled: _reminder,
          reminderAt: reminderAt,
          remindersJson: ReminderSpec.encode(specs),
          clearReminders: true,
          clearReminderAt: true,
          clearLocation: _clean(_location) == null,
          clearCourse: _clean(_course) == null,
          clearNotes: _clean(_notes) == null,
        );
        await widget.reminders.schedule(updated);
      } else {
        final e = await widget.repo.create(
          title: _title.text.trim(),
          dueDate: date,
          startTime: start,
          endTime: end,
          allDay: _allDay,
          location: _clean(_location),
          course: _clean(_course),
          category: _category,
          notes: _clean(_notes),
          reminderEnabled: _reminder,
          reminderAt: reminderAt,
          remindersJson: ReminderSpec.encode(specs),
          sourceType: 'manual',
        );
        await widget.reminders.schedule(e);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _toast('Could not save: $e');
      }
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete event?'),
        content: const Text('This will remove the event and its reminder.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true && widget.event != null) {
      await widget.reminders.cancel(widget.event!.id);
      await widget.repo.delete(widget.event!.id);
      if (mounted) Navigator.pop(context, true);
    }
  }

  Future<void> _complete() async {
    if (widget.event == null) return;
    await widget.reminders.cancel(widget.event!.id);
    await widget.repo.markCompleted(widget.event!.id);
    if (mounted) Navigator.pop(context, true);
  }

  static const _presets = <(String, int)>[
    ('At start', 0),
    ('30 min before', 30),
    ('1 hour before', 60),
    ('1 day before', 1440),
  ];

  Widget _presetChip((String, int) preset) {
    final (label, minutes) = preset;
    final selected =
        _specs.any((s) => s.minutesBefore == minutes && s.at == null);
    return GestureDetector(
      onTap: () => setState(() {
        if (selected) {
          _specs = _specs
              .where((s) => !(s.minutesBefore == minutes && s.at == null))
              .toList();
        } else {
          _specs = [
            ..._specs.where((s) => !(s.minutesBefore == minutes && s.at == null)),
            ReminderSpec(minutesBefore: minutes),
          ]..sort((a, b) => (b.minutesBefore ?? 0)
              .compareTo(a.minutesBefore ?? 0));
        }
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.accent : AppColors.accentSoft,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(label,
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppColors.accentInk)),
      ),
    );
  }

  Widget _customChip() {
    final custom = _specs.where((s) => s.at != null).toList();
    final label = custom.isEmpty ? 'Custom time…' : custom.first.label;
    return GestureDetector(
      onTap: _addCustomReminder,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: custom.isEmpty ? AppColors.surface2 : AppColors.accent,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
              color: custom.isEmpty ? AppColors.line : AppColors.accent),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.schedule_rounded,
              size: 14,
              color: custom.isEmpty ? AppColors.muted : Colors.white),
          const SizedBox(width: 5),
          Text(label,
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: custom.isEmpty ? AppColors.text : Colors.white)),
        ]),
      ),
    );
  }

  Future<void> _addCustomReminder() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
    );
    if (t == null) return;
    setState(() {
      _specs = [
        ..._specs.where((s) => s.at == null),
        ReminderSpec(at: DateTime(d.year, d.month, d.day, t.hour, t.minute)),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: AppColors.bgGradient),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.text),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(_isEdit ? 'Edit event' : 'New event'),
          actions: [
            if (_isEdit)
              IconButton(
                  icon: const Icon(Icons.check_circle_outline),
                  tooltip: 'Mark complete',
                  onPressed: _complete),
            if (_isEdit)
              IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFF9A3B22)),
                  tooltip: 'Delete',
                  onPressed: _delete),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
          child: Column(children: [
            _card(TextField(
              controller: _title,
              style: TextStyle(
                  fontFamily: 'Inter', fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text),
              decoration: const InputDecoration(
                  labelText: 'Title', border: InputBorder.none, enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none, filled: false, contentPadding: EdgeInsets.zero),
            )),
            const SizedBox(height: 12),
            _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('CATEGORY', style: TextStyle(fontFamily: 'Inter', fontSize: 11, letterSpacing: 2, color: AppColors.muted)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: CategoryStyle.all.entries.map((entry) {
                  final sel = entry.key == _category;
                  return GestureDetector(
                    onTap: () => setState(() => _category = entry.key),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: sel ? entry.value.fg : entry.value.bg,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(entry.value.icon, size: 16, color: sel ? Colors.white : entry.value.fg),
                        const SizedBox(width: 6),
                        Text(entry.value.label,
                            style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: sel ? Colors.white : entry.value.fg)),
                      ]),
                    ),
                  );
                }).toList(),
              ),
            ])),
            const SizedBox(height: 12),
            _card(Column(children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Date',
                    style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: AppColors.text)),
                subtitle: Text(DateFormat('EEEE, MMM d, yyyy').format(_date),
                    style: TextStyle(color: AppColors.muted, fontFamily: 'Inter')),
                trailing: Icon(Icons.calendar_today_outlined, color: AppColors.accent),
                onTap: () async {
                  final first = DateTime(2000);
                  final last = DateTime(2100);
                  // Clamp: events outside the picker range used to throw and
                  // made date editing silently fail.
                  var initial = DateTime(_date.year, _date.month, _date.day);
                  if (initial.isBefore(first)) initial = first;
                  if (initial.isAfter(last)) initial = last;
                  final d = await showDatePicker(
                    context: context,
                    initialDate: initial,
                    firstDate: first,
                    lastDate: last,
                  );
                  if (d != null) {
                    setState(() => _date = DateTime(d.year, d.month, d.day));
                  }
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('All day',
                    style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: AppColors.text)),
                value: _allDay,
                onChanged: (v) => setState(() {
                  _allDay = v;
                  if (!v) {
                    _start ??= const TimeOfDay(hour: 9, minute: 0);
                    _end ??= const TimeOfDay(hour: 10, minute: 0);
                  }
                }),
              ),
              if (!_allDay) ...[
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Start time',
                      style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: AppColors.text)),
                  subtitle: Text(_start == null ? 'Not set' : _start!.format(context),
                      style: TextStyle(color: AppColors.muted, fontFamily: 'Inter')),
                  onTap: () async {
                    final t = await showTimePicker(
                        context: context, initialTime: _start ?? TimeOfDay.now());
                    if (t != null) setState(() => _start = t);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('End time',
                      style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: AppColors.text)),
                  subtitle: Text(_end == null ? 'Not set' : _end!.format(context),
                      style: TextStyle(color: AppColors.muted, fontFamily: 'Inter')),
                  onTap: () async {
                    final t = await showTimePicker(
                        context: context, initialTime: _end ?? TimeOfDay.now());
                    if (t != null) setState(() => _end = t);
                  },
                ),
              ],
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Reminder',
                    style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: AppColors.text)),
                subtitle: Text(
                    _reminder
                        ? (_specs.isEmpty
                            ? (_allDay ? '9am the day before' : '1 hour before')
                            : _specs.map((s) => s.label).join(' · '))
                        : 'Off',
                    style: TextStyle(
                        color: AppColors.muted, fontFamily: 'Inter', fontSize: 12.5)),
                value: _reminder,
                onChanged: (v) => setState(() {
                  _reminder = v;
                  if (v && _specs.isEmpty) {
                    _specs = [
                      _allDay
                          ? ReminderSpec.allDayDefault
                          : ReminderSpec.timedDefault
                    ];
                  }
                }),
              ),
              if (_reminder) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('REMIND ME',
                            style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 11,
                                letterSpacing: 2,
                                color: AppColors.muted)),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          ..._presets.map(_presetChip),
                          _customChip(),
                        ]),
                      ]),
                ),
              ],
            ])),
            const SizedBox(height: 12),
            _card(Column(children: [
              TextField(controller: _location, decoration: _plain('Location')),
              const Divider(height: 1),
              TextField(controller: _course, decoration: _plain('Course')),
              const Divider(height: 1),
              TextField(controller: _notes, maxLines: 3, decoration: _plain('Notes')),
            ])),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  InputDecoration _plain(String label) => InputDecoration(
      labelText: label,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      contentPadding: const EdgeInsets.symmetric(vertical: 6));

  Widget _card(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(22),
          boxShadow: AppColors.cardShadow,
        ),
        child: child,
      );
}
