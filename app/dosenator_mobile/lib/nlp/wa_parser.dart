// WhatsApp chat export (.txt) -> cleaned, anonymised, labelled messages.
//
// Implements the preprocessing steps of slide 03.1: parsing, filtering,
// anonymisation, normalisation and metadata labelling.
import 'text_utils.dart';

class WaMessage {
  WaMessage({required this.time, required this.sender, required this.text, this.system = false});

  final DateTime time;
  final String? sender; // null for system messages
  String text;
  final bool system;
  String role = '';
  String jenis = 'lainnya';
}

class WaSender {
  WaSender(this.name);
  final String name;
  int count = 0;
  String role = '';
}

class WaParseResult {
  WaParseResult(this.messages, this.senders, this.stats);
  final List<WaMessage> messages; // user messages kept after filtering
  final List<WaSender> senders; // ordered by message count
  final Map<String, int> stats;

  DateTime? get first => messages.isEmpty ? null : messages.first.time;
  DateTime? get last => messages.isEmpty ? null : messages.last.time;
}

class WaParser {
  static final RegExp _head = RegExp(
    r'^\u200e?\[?(\d{1,4})[/.\-](\d{1,2})[/.\-](\d{1,4}),?\s+(\d{1,2})[:.](\d{2})(?:[:.](\d{2}))?'
    r'[\s\u202f]*([AaPp]\.?\s?[Mm]\.?)?\]?\s*(?:-\s+)?(.*)$',
  );

  static final RegExp _media = RegExp(
      r'<Media omitted>|<Media tidak disertakan>|\(file attached\)|\(file terlampir\)|'
      r'image omitted|video omitted|sticker omitted|audio omitted|document omitted|GIF omitted|'
      r'<attached: [^>]*>',
      caseSensitive: false);
  static final RegExp _deleted = RegExp(
      r'^(This message was deleted|You deleted this message|Pesan ini (telah )?dihapus|Anda menghapus pesan ini)\.?$',
      caseSensitive: false);
  static final RegExp _edited = RegExp(r'<This message was edited>|<Pesan ini diedit>', caseSensitive: false);

  static final RegExp _izin = RegExp(
      r'izin.{0,40}(tidak (dapat|bisa)?\s*(untuk )?(mengikuti|menghadiri|hadir|masuk)|untuk tidak|sakit|berhalangan)|'
      r'tidak (bisa|dapat) hadir|surat (izin|sakit|dokter)',
      caseSensitive: false,
      dotAll: true);
  static final RegExp _tugas = RegExp(
      r'tugas|deadline|dikumpul|kumpulkan|submit|kerjakan|dikerjakan|batas waktu|paling lambat|proposal|laporan|revisi',
      caseSensitive: false);
  static final RegExp _materi = RegExp(r'modul|materi|\.pdf|ppt|slide|bacaan|referensi|jurnal|acuan',
      caseSensitive: false);
  static final RegExp _pengumuman = RegExp(
      r'info|pengumuman|diumumkan|ruang|jadwal|kelas (di)?ganti|libur|uts|uas|kuliah (online|offline|ditiadakan)|zoom|meet',
      caseSensitive: false);
  static final RegExp _tanya = RegExp(r'\?|izin bertanya|mau tanya|boleh tanya|bagaimana|kapan', caseSensitive: false);

  static final RegExp _phone = RegExp(r'(\+?62[\s\-]?|\b0)8[\d\s\-]{7,14}\d');
  static final RegExp _email = RegExp(r'[\w.+\-]+@[\w\-]+\.[\w.\-]+');
  static final RegExp _mention = RegExp(r'@\+?\d{6,}|@[\w.]{3,}');
  static final RegExp _nim = RegExp(r'\b\d{8,14}\b');

  static final RegExp _dosenHint =
      RegExp(r'\b(pak|bu|bpk|ibu|dosen|dr|prof|m\.?kom|s\.?kom|m\.?t|m\.?si|m\.?m)\b', caseSensitive: false);
  static final RegExp _ketuaHint = RegExp(r'ketua|komting|kosma|pj\b|ketkel', caseSensitive: false);

  /// Parses an export. [roleOverrides] maps sender name -> 'DOSEN' or
  /// 'KETUA_KELAS' (chosen by the user); others become MHS_01, MHS_02, ...
  static WaParseResult parse(String raw, {Map<String, String> roleOverrides = const {}}) {
    final lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    // Pass 1: decide the date order (D/M or M/D) from the data itself.
    var dayFirst = true;
    var sawAmPm = false;
    var firstOver12 = false, secondOver12 = false;
    for (final l in lines.take(4000)) {
      final m = _head.firstMatch(l);
      if (m == null) continue;
      final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
      if (a > 12 && a <= 31) firstOver12 = true;
      if (b > 12) secondOver12 = true;
      if (m.group(7) != null) sawAmPm = true;
    }
    if (secondOver12 && !firstOver12) {
      dayFirst = false;
    } else if (!firstOver12 && sawAmPm) {
      dayFirst = false; // US-style export (e.g. 9/14/26, 10:20 AM)
    }

    // Pass 2: records (multi-line messages are joined).
    final recs = <WaMessage>[];
    for (final l in lines) {
      final m = _head.firstMatch(l);
      if (m != null) {
        final t = _toTime(m, dayFirst);
        final rest = m.group(8)!.trim();
        if (t != null) {
          final sep = rest.indexOf(': ');
          if (sep > 0 && sep <= 80) {
            recs.add(WaMessage(time: t, sender: _cleanName(rest.substring(0, sep)), text: rest.substring(sep + 2)));
          } else {
            recs.add(WaMessage(time: t, sender: null, text: rest, system: true));
          }
          continue;
        }
      }
      if (recs.isNotEmpty) recs.last.text += '\n$l';
    }

    final stats = <String, int>{
      'entri': recs.length,
      'sistem': recs.where((r) => r.system).length,
      'media': 0,
      'dihapus': 0,
      'daftar_berantai': 0,
    };

    // Pass 3: filtering.
    final users = <WaMessage>[];
    for (final r in recs) {
      if (r.system) continue;
      var text = r.text.replaceAll(_edited, '').trim();
      if (_deleted.hasMatch(text)) {
        stats['dihapus'] = stats['dihapus']! + 1;
        continue;
      }
      if (_media.hasMatch(text)) {
        stats['media'] = stats['media']! + 1;
        text = text.replaceAll(_media, '').trim();
        if (text.isEmpty) continue;
      }
      r.text = text;
      users.add(r);
    }
    stats['pesan_user'] = users.length;

    // Chain lists (attendance lists copied and extended by each person):
    // keep only the last version.
    final kept = <WaMessage>[];
    for (var i = 0; i < users.length; i++) {
      final cur = users[i];
      if (_isNumberedList(cur.text)) {
        final next = users.skip(i + 1).take(30).firstWhere(
              (n) => _isNumberedList(n.text) && _sameListHead(cur.text, n.text),
              orElse: () => WaMessage(time: cur.time, sender: null, text: ''),
            );
        if (next.text.isNotEmpty) {
          stats['daftar_berantai'] = stats['daftar_berantai']! + 1;
          continue;
        }
      }
      kept.add(cur);
    }

    // Senders and roles.
    final senders = <String, WaSender>{};
    for (final r in kept) {
      senders.putIfAbsent(r.sender!, () => WaSender(r.sender!)).count++;
    }
    final ordered = senders.values.toList()..sort((a, b) => b.count.compareTo(a.count));
    final hasDosenOverride = roleOverrides.values.contains('DOSEN');
    final hasKetuaOverride = roleOverrides.values.contains('KETUA_KELAS');
    var mhs = 0;
    var ketuaGiven = hasKetuaOverride;
    // first-appearance order for stable MHS numbering
    for (final r in kept) {
      final s = senders[r.sender!]!;
      if (s.role.isNotEmpty) continue;
      final o = roleOverrides[s.name];
      if (o != null && o.isNotEmpty) {
        s.role = o;
      } else if (!hasDosenOverride && _dosenHint.hasMatch(s.name) && !_ketuaHint.hasMatch(s.name)) {
        s.role = 'DOSEN';
      } else if (!ketuaGiven && _ketuaHint.hasMatch(s.name)) {
        s.role = 'KETUA_KELAS';
        ketuaGiven = true;
      } else {
        mhs++;
        s.role = 'MHS_${mhs.toString().padLeft(2, '0')}';
      }
    }

    // Anonymisation + normalisation + labels.
    final nameTokens = <(RegExp, String)>[];
    for (final s in ordered) {
      final full = s.name.replaceAll(RegExp(r'[~()\[\]]'), ' ').trim();
      if (full.length >= 3) {
        nameTokens.add((RegExp(r'(?<!\w)' + RegExp.escape(full) + r'(?!\w)', caseSensitive: false), s.role));
      }
      for (final part in full.split(RegExp(r'\s+'))) {
        final p = part.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
        if (p.length >= 4 && !stopwords.contains(p.toLowerCase()) && !_commonWords.contains(p.toLowerCase())) {
          nameTokens.add((RegExp(r'(?<!\w)' + RegExp.escape(p) + r'(?!\w)', caseSensitive: false), s.role));
        }
      }
    }
    for (final r in kept) {
      r.role = senders[r.sender!]!.role;
      var t = r.text;
      t = t.replaceAll(_email, '[EMAIL]');
      t = t.replaceAll(_mention, '[MENTION]');
      t = t.replaceAll(_phone, '[NO_HP]');
      t = t.replaceAll(_nim, '[NIM]');
      for (final (re, role) in nameTokens) {
        t = t.replaceAll(re, '[$role]');
      }
      t = normalizeChatText(t);
      r.text = t;
      r.jenis = _label(t);
    }
    kept.removeWhere((r) => r.text.trim().isEmpty);

    for (final j in const ['izin', 'tugas', 'materi', 'pengumuman', 'tanya']) {
      stats['jenis_$j'] = kept.where((r) => r.jenis == j).length;
    }
    stats['pengirim'] = ordered.length;
    return WaParseResult(kept, ordered, stats);
  }

  static String _label(String t) {
    if (_izin.hasMatch(t)) return 'izin';
    if (_tugas.hasMatch(t)) return 'tugas';
    if (_materi.hasMatch(t)) return 'materi';
    if (_pengumuman.hasMatch(t)) return 'pengumuman';
    if (_tanya.hasMatch(t)) return 'tanya';
    return 'lainnya';
  }

  static DateTime? _toTime(RegExpMatch m, bool dayFirst) {
    var a = int.parse(m.group(1)!), b = int.parse(m.group(2)!), c = int.parse(m.group(3)!);
    int y, mo, d;
    if (m.group(1)!.length == 4) {
      y = a;
      mo = b;
      d = c;
    } else {
      y = c < 100 ? 2000 + c : c;
      if (dayFirst) {
        d = a;
        mo = b;
      } else {
        mo = a;
        d = b;
      }
    }
    var h = int.parse(m.group(4)!);
    final mi = int.parse(m.group(5)!);
    final ampm = m.group(7)?.toLowerCase().replaceAll(RegExp(r'[^ap]'), '');
    if (ampm == 'p' && h < 12) h += 12;
    if (ampm == 'a' && h == 12) h = 0;
    if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59) return null;
    return DateTime(y, mo, d, h, mi);
  }

  static String _cleanName(String s) =>
      s.replaceAll(RegExp(r'[\u200e\u200f\u202a-\u202e]'), '').replaceFirst(RegExp(r'^~\s*'), '').trim();

  static bool _isNumberedList(String t) =>
      RegExp(r'^\s*\d{1,2}[.)]\s*\S', multiLine: true).allMatches(t).length >= 5;

  static bool _sameListHead(String a, String b) {
    String head(String s) => s.split('\n').where((l) => l.trim().isNotEmpty).take(2).join('\n').trim();
    return head(a) == head(b);
  }

  static const Set<String> _commonWords = {
    'kelas', 'ketua', 'umb', 'mercu', 'buana', 'putra', 'putri', 'dosen', 'admin', 'grup', 'info',
    'siang', 'malam', 'pagi', 'sore', 'metlit', 'tugas', 'kampus', 'nusantara', 'indonesia',
  };
}
