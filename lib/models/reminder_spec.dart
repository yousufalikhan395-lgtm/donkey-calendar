import 'dart:convert';

/// One reminder rule attached to an event.
///
/// A rule is either relative ([minutesBefore], measured from the event start,
/// or from 9am on the due date for all-day events) or absolute ([at]).
class ReminderSpec {
  final int? minutesBefore;
  final DateTime? at;

  const ReminderSpec({this.minutesBefore, this.at});

  /// Default lead times used when the user did not pick one.
  static const int defaultAllDayMinutes = 24 * 60; // 9am the day before
  static const int defaultTimedMinutes = 60; // 1 hour before

  static const allDayDefault = ReminderSpec(minutesBefore: defaultAllDayMinutes);
  static const timedDefault = ReminderSpec(minutesBefore: defaultTimedMinutes);

  bool get isValid =>
      at != null || (minutesBefore != null && minutesBefore! >= 0);

  Map<String, dynamic> toJson() => {
        if (minutesBefore != null) 'minutes_before': minutesBefore,
        if (at != null) 'at': at!.toIso8601String(),
      };

  factory ReminderSpec.fromJson(Map<String, dynamic> j) {
    final m = j['minutes_before'];
    return ReminderSpec(
      minutesBefore: m is num ? m.toInt() : int.tryParse('$m'),
      at: j['at'] == null ? null : DateTime.tryParse(j['at'].toString()),
    );
  }

  ReminderSpec copyWith({int? minutesBefore, DateTime? at}) => ReminderSpec(
        minutesBefore: minutesBefore ?? this.minutesBefore,
        at: at ?? this.at,
      );

  /// Human label such as "30 min before", "2 hours before", "1 day before".
  String get label {
    if (at != null) return 'at ${_fmtMinutes(at!.hour, at!.minute)}';
    final m = minutesBefore ?? 0;
    if (m == 0) return 'at start';
    if (m % 1440 == 0) {
      final d = m ~/ 1440;
      return '$d day${d == 1 ? '' : 's'} before';
    }
    if (m % 60 == 0) {
      final h = m ~/ 60;
      return '$h hour${h == 1 ? '' : 's'} before';
    }
    return '$m min before';
  }

  /// Parses a list of rules from the DB JSON column.
  static List<ReminderSpec> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return data
          .whereType<Map>()
          .map((m) => ReminderSpec.fromJson(Map<String, dynamic>.from(m)))
          .where((s) => s.isValid)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static String? encode(List<ReminderSpec> specs) {
    final valid = specs.where((s) => s.isValid).toList();
    if (valid.isEmpty) return null;
    return jsonEncode(valid.map((s) => s.toJson()).toList());
  }

  static String _fmtMinutes(int h, int m) {
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
  }
}
