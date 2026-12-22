// Knowledge-base records and the chunking step of the RAG pipeline.
import 'dart:convert';
import 'dart:typed_data';

import '../nlp/text_utils.dart';
import '../nlp/wa_parser.dart';

enum DocKind {
  materi('Materi'),
  chat('Chat Grup'),
  catatan('Catatan');

  const DocKind(this.label);
  final String label;
}

class KDoc {
  KDoc({
    required this.id,
    required this.title,
    required this.kind,
    required this.added,
    this.stats = const {},
  });

  final String id;
  final String title;
  final DocKind kind;
  final DateTime added;
  final Map<String, Object> stats;

  Map<String, Object?> toJson() =>
      {'id': id, 'title': title, 'kind': kind.name, 'added': added.toIso8601String(), 'stats': stats};

  factory KDoc.fromJson(Map<String, dynamic> j) => KDoc(
        id: j['id'] as String,
        title: j['title'] as String,
        kind: DocKind.values.byName(j['kind'] as String),
        added: DateTime.parse(j['added'] as String),
        stats: Map<String, Object>.from(j['stats'] as Map? ?? const {}),
      );
}

class KChunk {
  KChunk({
    required this.id,
    required this.docId,
    required this.kind,
    required this.source,
    required this.text,
    this.meta = const {},
    this.vec,
  });

  final String id;
  final String docId;
  final DocKind kind;

  /// Human-readable citation, e.g. "Modul 2 · hlm. 3–5" or "Chat grup · 21 Sep 2026".
  final String source;
  final String text;
  final Map<String, Object> meta;
  Float32List? vec;

  // filled by the retriever
  List<String>? terms;

  Map<String, Object?> toJson() => {
        'id': id,
        'doc': docId,
        'kind': kind.name,
        'src': source,
        'text': text,
        'meta': meta,
        if (vec != null) 'vec': base64Encode(vec!.buffer.asUint8List(vec!.offsetInBytes, vec!.lengthInBytes)),
      };

  factory KChunk.fromJson(Map<String, dynamic> j) {
    Float32List? v;
    final s = j['vec'] as String?;
    if (s != null) {
      final bytes = base64Decode(s);
      v = Float32List.view(Uint8List.fromList(bytes).buffer, 0, bytes.length ~/ 4);
    }
    return KChunk(
      id: j['id'] as String,
      docId: j['doc'] as String,
      kind: DocKind.values.byName(j['kind'] as String),
      source: j['src'] as String,
      text: j['text'] as String,
      meta: Map<String, Object>.from(j['meta'] as Map? ?? const {}),
      vec: v,
    );
  }
}

const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
String tanggalId(DateTime t) => '${t.day} ${_bulan[t.month - 1]} ${t.year}';

/// "Modul 2 Paradigma & Etika Penelitian" -> "Modul 2"; other titles are kept.
String shortTitle(String title) {
  final m = RegExp(r'(modul|bab|pertemuan|materi)\s*(\d+)', caseSensitive: false).firstMatch(title);
  if (m != null) {
    final w = m.group(1)!;
    return '${w[0].toUpperCase()}${w.substring(1).toLowerCase()} ${m.group(2)}';
  }
  return title.length > 28 ? '${title.substring(0, 26)}…' : title;
}

class Chunker {
  /// Slide 03.4: ±300–500 tokens per chunk with ±50 tokens overlap.
  /// With ~1.6 RWKV tokens per Indonesian word: 220 words ≈ 350 tokens,
  /// 32 words ≈ 50 tokens.
  static const int wordsPerChunk = 220;
  static const int overlapWords = 32;

  /// Chunks a document given per page (index 0 = page 1).
  static List<KChunk> pages(String docId, String title, List<String> pages, {DocKind kind = DocKind.materi}) {
    final words = <(String, int)>[]; // (word, page)
    for (var p = 0; p < pages.length; p++) {
      final clean = pages[p]
          .replaceAll(RegExp(r'-\n(?=\w)'), '') // hyphenated line breaks
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      for (final w in clean.split(' ')) {
        if (w.isNotEmpty) words.add((w, p + 1));
      }
    }
    final short = shortTitle(title);
    final out = <KChunk>[];
    var i = 0;
    while (i < words.length) {
      final end = (i + wordsPerChunk).clamp(0, words.length);
      final slice = words.sublist(i, end);
      final p0 = slice.first.$2, p1 = slice.last.$2;
      final src = kind == DocKind.materi
          ? (p0 == p1 ? '$short · hlm. $p0' : '$short · hlm. $p0–$p1')
          : short;
      out.add(KChunk(
        id: '$docId#${out.length}',
        docId: docId,
        kind: kind,
        source: src,
        text: slice.map((e) => e.$1).join(' '),
        meta: {'hlm_awal': p0, 'hlm_akhir': p1, 'judul': title},
      ));
      if (end == words.length) break;
      i = end - overlapWords;
    }
    return out;
  }

  /// Chat messages grouped per day (then split to the chunk size).
  static List<KChunk> chat(String docId, WaParseResult chat) {
    final out = <KChunk>[];
    final byDay = <String, List<WaMessage>>{};
    for (final m in chat.messages) {
      byDay.putIfAbsent('${m.time.year}-${m.time.month}-${m.time.day}', () => []).add(m);
    }
    for (final day in byDay.values) {
      final date = day.first.time;
      final lines = <String>[];
      var words = 0;
      final jenis = <String>{};
      void flush() {
        if (lines.isEmpty) return;
        out.add(KChunk(
          id: '$docId#${out.length}',
          docId: docId,
          kind: DocKind.chat,
          source: 'Chat grup · ${tanggalId(date)}',
          text: lines.join('\n'),
          meta: {
            'tanggal': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
            'jenis': jenis.join(','),
          },
        ));
        lines.clear();
        jenis.clear();
        words = 0;
      }

      for (final m in day) {
        final hh = '${m.time.hour.toString().padLeft(2, '0')}.${m.time.minute.toString().padLeft(2, '0')}';
        final line = '[$hh] ${m.role} (${m.jenis}): ${m.text.replaceAll('\n', ' / ')}';
        final w = wordTokens(line).length;
        if (words + w > wordsPerChunk && lines.isNotEmpty) flush();
        lines.add(line);
        jenis.add(m.jenis);
        words += w;
      }
      flush();
    }
    return out;
  }
}
