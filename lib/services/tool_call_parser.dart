import 'dart:convert';

class ToolCall {
  final String name;
  final Map<String, dynamic> arguments;
  final String rawJson;

  ToolCall({required this.name, required this.arguments, required this.rawJson});
}

class ParseResult {
  final String visibleText;
  final List<ToolCall> calls;
  final String? error;

  ParseResult({required this.visibleText, required this.calls, this.error});
}

class ToolCallParser {
  static const _open = '<tool_call>';
  static const _close = '</tool_call>';

  /// Matches any casing and optional attributes/suffixes models like to add,
  /// e.g. `<tool_call name="create_event">` or `</tool_call >`.
  static final _openRe = RegExp(r'<tool_call\b[^>]*>', caseSensitive: false);
  static final _closeRe = RegExp(r'</tool_call\s*>', caseSensitive: false);

  ParseResult parse(String text) {
    final calls = <ToolCall>[];
    final buffer = StringBuffer();
    String? error;
    var i = 0;

    while (i < text.length) {
      final open = _openRe.firstMatch(text.substring(i));
      if (open == null) {
        buffer.write(text.substring(i));
        break;
      }
      final start = i + open.start;
      buffer.write(text.substring(i, start));
      final bodyStart = i + open.end;
      final close = _closeRe.firstMatch(text.substring(bodyStart));
      if (close == null) {
        // Incomplete tool call at end of stream — drop it from visible text.
        error = 'The AI response was incomplete. Please try again.';
        break;
      }
      final jsonRaw =
          text.substring(bodyStart, bodyStart + close.start).trim();
      final call = _parseCall(jsonRaw);
      if (call != null) {
        calls.add(call);
      } else {
        error ??= 'Could not understand the event data. Please try again.';
      }
      i = bodyStart + close.end;
    }

    return ParseResult(
      visibleText: buffer.toString().trim(),
      calls: calls,
      error: error,
    );
  }

  /// Strips tool calls (and any dangling half-written one) from streamed text.
  static String strip(String text) {
    final out = StringBuffer();
    var i = 0;
    while (i < text.length) {
      final open = _openRe.firstMatch(text.substring(i));
      if (open == null) {
        out.write(text.substring(i));
        break;
      }
      out.write(text.substring(i, i + open.start));
      final bodyStart = i + open.end;
      final close = _closeRe.firstMatch(text.substring(bodyStart));
      if (close == null) break; // still streaming the call — hide it
      i = bodyStart + close.end;
    }
    return out.toString();
  }

  ToolCall? _parseCall(String raw) {
    final jsonStr = _extractJson(raw);
    if (jsonStr == null) return null;
    final decoded = _decode(jsonStr) ?? _decode(_repair(jsonStr) ?? '');
    if (decoded is! Map) return null;
    var name = decoded['name']?.toString();
    var args = decoded['arguments'] ?? decoded['args'] ?? decoded['parameters'];
    // Bare-arguments style: {"title": ..., "date": ...}
    if (name == null) {
      name = decoded['tool']?.toString() ?? decoded['function']?.toString();
    }
    if (args is String) args = _decode(args);
    if (name == null || args is! Map) return null;
    return ToolCall(
      name: name.trim(),
      arguments: Map<String, dynamic>.from(args),
      rawJson: raw,
    );
  }

  dynamic _decode(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// Brace-depth extraction of the first balanced JSON object.
  String? _extractJson(String raw) {
    final start = raw.indexOf('{');
    if (start == -1) return null;
    var depth = 0;
    var inString = false;
    var escape = false;
    for (var i = start; i < raw.length; i++) {
      final c = raw[i];
      if (inString) {
        if (escape) {
          escape = false;
        } else if (c == '\\') {
          escape = true;
        } else if (c == '"') {
          inString = false;
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) return raw.substring(start, i + 1);
      }
    }
    return null;
  }

  /// Remove trailing commas before } or ].
  String? _repair(String raw) {
    final repaired = raw.replaceAllMapped(
      RegExp(r',\s*([}\]])'),
      (m) => m.group(1)!,
    );
    return repaired == raw ? null : repaired;
  }
}
