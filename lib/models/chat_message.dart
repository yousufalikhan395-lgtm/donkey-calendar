import '../db/app_database.dart';
import '../services/calendar_tool_executor.dart';

class ChatMessage {
  final String id;
  final String role;
  final String content;
  final DateTime timestamp;
  final String? imagePath;

  // Runtime-only calendar results (not persisted to chat history).
  final List<CalendarEvent>? savedEvents;
  final List<EventChange>? changes;
  final List<String>? notes;
  final List<Map<String, dynamic>>? pendingBatch;
  final String? parseError;

  ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    DateTime? timestamp,
    this.imagePath,
    this.savedEvents,
    this.changes,
    this.notes,
    this.pendingBatch,
    this.parseError,
  }) : timestamp = timestamp ?? DateTime.now();

  ChatMessage copyWith({
    String? content,
    List<CalendarEvent>? savedEvents,
    List<EventChange>? changes,
    List<String>? notes,
    List<Map<String, dynamic>>? pendingBatch,
    String? parseError,
    bool clearSavedEvents = false,
    bool clearChanges = false,
    bool clearNotes = false,
    bool clearPendingBatch = false,
    bool clearParseError = false,
  }) =>
      ChatMessage(
        id: id,
        role: role,
        content: content ?? this.content,
        timestamp: timestamp,
        imagePath: imagePath,
        savedEvents: clearSavedEvents ? null : (savedEvents ?? this.savedEvents),
        changes: clearChanges ? null : (changes ?? this.changes),
        notes: clearNotes ? null : (notes ?? this.notes),
        pendingBatch:
            clearPendingBatch ? null : (pendingBatch ?? this.pendingBatch),
        parseError: clearParseError ? null : (parseError ?? this.parseError),
      );

  ChatMessage copyWithContent(String content) => copyWith(content: content);

  Map<String, dynamic> toJson() => {
        'id': id, 'role': role, 'content': content,
        'timestamp': timestamp.toIso8601String(),
        'imagePath': imagePath,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: j['id'], role: j['role'], content: j['content'],
        timestamp: DateTime.parse(j['timestamp']),
        imagePath: j['imagePath'],
      );
}
