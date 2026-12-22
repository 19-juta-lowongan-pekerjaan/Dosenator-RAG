// Turning the raw token bytes from the engine into clean, streamable text.
import 'dart:convert';

/// RWKV's World tokenizer has byte-level tokens, so one emoji or accented
/// letter can arrive split over several tokens. This buffers bytes and only
/// releases complete UTF-8 sequences.
class Utf8Stream {
  final List<int> _pending = [];

  String add(List<int> bytes) {
    _pending.addAll(bytes);
    final n = _completePrefix(_pending);
    if (n == 0) return '';
    final text = utf8.decode(_pending.sublist(0, n), allowMalformed: true);
    _pending.removeRange(0, n);
    return text;
  }

  String flush() {
    if (_pending.isEmpty) return '';
    final text = utf8.decode(_pending, allowMalformed: true);
    _pending.clear();
    return text;
  }

  static int _completePrefix(List<int> b) {
    var i = b.length - 1;
    var cont = 0;
    while (i >= 0 && (b[i] & 0xC0) == 0x80 && cont < 3) {
      i--;
      cont++;
    }
    if (i < 0) return b.length; // only continuation bytes: malformed, flush
    final lead = b[i];
    final need = lead < 0x80
        ? 1
        : (lead & 0xE0) == 0xC0
            ? 2
            : (lead & 0xF0) == 0xE0
                ? 3
                : (lead & 0xF8) == 0xF0
                    ? 4
                    : 1;
    return (b.length - i >= need) ? b.length : i;
  }
}

/// Stops generation at any stop string without ever showing part of it:
/// text that could be the beginning of a stop string is held back until it
/// is clear that it is not.
class StopMatcher {
  StopMatcher(this.stops);

  final List<String> stops;
  String _held = '';
  bool stopped = false;

  /// Feed new text; returns the part that is safe to show.
  String push(String text) {
    if (stopped) return '';
    _held += text;
    for (final s in stops) {
      final i = _held.indexOf(s);
      if (i >= 0) {
        stopped = true;
        final out = _held.substring(0, i);
        _held = '';
        return out;
      }
    }
    var keep = 0;
    for (final s in stops) {
      for (var k = s.length - 1; k > keep; k--) {
        if (_held.endsWith(s.substring(0, k))) {
          keep = k;
          break;
        }
      }
    }
    final out = _held.substring(0, _held.length - keep);
    _held = _held.substring(_held.length - keep);
    return out;
  }

  String flush() {
    final out = stopped ? '' : _held;
    _held = '';
    return out;
  }
}

/// Removes reasoning blocks (`<think>...</think>`) and the leftovers of the
/// partial `</think` prefix used to switch thinking off.
String cleanAnswer(String raw) {
  var s = raw;
  s = s.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
  final open = s.indexOf('<think>');
  if (open >= 0) s = s.substring(0, open); // unterminated reasoning
  if (s.startsWith('>')) s = s.substring(1);
  return s.trim();
}
