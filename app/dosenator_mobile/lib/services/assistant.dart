// The query pipeline of slide 03.4: question -> embedding -> top-k retrieval
// -> (web agent if the material is not enough) -> prompt -> RWKV-V7 ->
// answer + sources. Also the "Analisis Pesan" flow of slide 05.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/native_engine.dart';
import '../engine/prompt_format.dart';
import '../engine/text_stream.dart';
import '../nlp/text_utils.dart';
import '../nlp/urgency.dart';
import '../rag/chunk.dart';
import '../rag/retriever.dart';
import 'app_state.dart';
import 'web_agent.dart';

enum Phase { retrieving, web, prefill, generating, done, cancelled, error }

class Evidence {
  const Evidence(this.hit, this.index, this.quote, {this.when, this.who, this.sameMessage = false});
  final Hit hit;
  final int index; // 1-based, as in the [n] citations
  final String quote;
  final String? when; // "16 Sep 2026, 13.40" for chat lines
  final String? who; // DOSEN, KETUA_KELAS, MHS_01 ...
  final bool sameMessage; // the analysed message itself, found in the chat
}

class AnswerSession extends ChangeNotifier {
  AnswerSession(this.input);

  final String input;
  Phase phase = Phase.retrieving;
  String raw = '';
  List<Hit> hits = const [];
  List<WebSnippet> web = const [];
  GenStats? stats;
  int promptTokens = 0;
  String? error;
  UrgencyResult? urgency;
  bool usedModel = false;
  bool lowConfidence = false;
  final Stopwatch clock = Stopwatch()..start();

  /// Text the model should not repeat (the analysed message); lines that
  /// mostly quote it are dropped.
  String? echoOf;

  /// "Bukti" of an analysis: the most relevant line of each retrieved chunk.
  List<Evidence> evidence = const [];

  /// Steps the web agent took (search, reformulate, pick).
  List<String> agentTrace = const [];

  String get text {
    var s = cleanAnswer(raw);
    if (echoOf != null) s = removeEcho(s, echoOf!);
    if (stats?.stopReason == 'max') s = _trimToSentence(s);
    return s;
  }

  /// Small models sometimes copy the prompt back. Keeps the first line, then
  /// drops lines that mostly repeat [source].
  static String removeEcho(String s, String source) {
    final src = indexTerms(source).toSet();
    if (src.length < 3) return s;
    final lines = s.split('\n');
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final t = indexTerms(lines[i]);
      final overlap = t.isEmpty ? 0.0 : t.where(src.contains).length / t.length;
      if (i > 0 && t.length >= 3 && overlap >= 0.6) continue;
      out.add(lines[i]);
    }
    return out.join('\n').trim();
  }

  bool get running => phase.index < Phase.done.index;

  void changed() => notifyListeners();

  void _set(Phase p) {
    phase = p;
    if (!running) clock.stop();
    notifyListeners();
  }

  @visibleForTesting
  static String trimToSentence(String s) => _trimToSentence(s);

  static String _trimToSentence(String s) {
    // drop a dangling list marker or unfinished heading ("3.", "- ", "**Cara")
    s = s.replaceFirst(RegExp(r'\n[ \t]*(\d+[.)]|[-•*]|#{1,4}|\*\*)[^\n]*$'), '').trimRight();
    final i = s.lastIndexOf(RegExp(r'[.!?)](\s|$)'));
    return (i > s.length * 0.5) ? s.substring(0, i + 1) : '$s…';
  }
}

class Assistant {
  Assistant(this.app);
  final AppState app;
  AnswerSession? _current;

  void cancel() {
    final s = _current;
    if (s != null && s.running) {
      app.llm.cancel();
      s._set(Phase.cancelled);
    }
  }

  /// Keeps the sentences of a chunk that share the most terms with the query,
  /// so the prompt stays short (fast prefill on a phone).
  static String focus(String text, String query, int maxWords) {
    final words = text.split(RegExp(r'\s+'));
    if (words.length <= maxWords) return text;
    final q = indexTerms(query).toSet();
    final parts = text
        .split(RegExp(r'(?<=[.!?])\s+|\n'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final scored = <(int, double)>[];
    for (var i = 0; i < parts.length; i++) {
      final t = indexTerms(parts[i]);
      final overlap = t.where(q.contains).length;
      scored.add((i, overlap + (i == 0 ? 0.3 : 0) - i * 0.001));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final keep = <int>{};
    var n = 0;
    for (final (i, _) in scored) {
      final w = parts[i].split(RegExp(r'\s+')).length;
      if (n + w > maxWords && keep.isNotEmpty) continue;
      keep.add(i);
      n += w;
      if (n >= maxWords) break;
    }
    final ordered = keep.toList()..sort();
    final out = ordered.map((i) => parts[i]).join(' … ');
    final ow = out.split(RegExp(r'\s+'));
    return ow.length > maxWords + 20 ? '${ow.take(maxWords + 20).join(' ')}…' : out;
  }

  String _contextBlock(List<Hit> hits, List<WebSnippet> web, String query) {
    final b = StringBuffer();
    for (var i = 0; i < hits.length; i++) {
      final c = hits[i].chunk;
      // "dikirim" keeps small models from reading the posting date as a deadline
      final src = c.kind == DocKind.chat ? c.source.replaceFirst(' · ', ', dikirim ') : c.source;
      b.writeln('[${i + 1}] ($src) ${focus(c.text, query, app.settings.ctxWords)}');
    }
    for (var i = 0; i < web.length; i++) {
      final w = web[i].text.split(' ');
      b.writeln('[W${i + 1}] (Wikipedia: ${web[i].title}) ${w.take(app.settings.ctxWords).join(' ')}');
    }
    return b.toString().trim();
  }

  static final _chatLine = RegExp(r'^\[(\d{2}\.\d{2})\] ([A-Z_0-9]+) \((\w+)\): (.*)$');
  // a concrete time ("paling lambat Jumat 26 September jam 23.59")
  static final _deadlineWords = RegExp(
      r'paling lambat|deadline|tenggat|batas waktu|jam \d|pukul \d|\d{1,2} (jan|feb|mar|apr|mei|jun|jul|agu|sep|okt|nov|des)|'
      r'\b(senin|selasa|rabu|kamis|jumat|sabtu|minggu)\b',
      caseSensitive: false);

  /// Picks the line of [h] that best supports reading [msg]: shared terms,
  /// with a bonus for dates and deadlines. The message itself, when it is in
  /// the chat, is reported as such.
  static Evidence evidenceFor(Hit h, int index, String msg) {
    final msgTerms = indexTerms(msg).toSet();
    final c = h.chunk;
    final lines = c.kind == DocKind.chat
        ? c.text.split('\n')
        : c.text.split(RegExp(r'(?<=[.!?])\s+')).where((l) => l.trim().isNotEmpty).toList();
    String date() => c.source.contains(' · ') ? c.source.split(' · ').last : '';
    Evidence? same;
    Evidence? best;
    var bestScore = -1.0;
    var bestDated = false;
    for (final line in lines) {
      final m = _chatLine.firstMatch(line);
      final text = m?.group(4) ?? line.trim();
      final terms = indexTerms(text);
      if (terms.isEmpty) continue;
      final shared = terms.where(msgTerms.contains).toSet().length;
      final isSame = msgTerms.isNotEmpty && shared >= msgTerms.length * 0.8;
      final when = m == null ? null : '${date()}, ${m.group(1)}';
      if (isSame) {
        same ??= Evidence(h, index, text, when: when, who: m?.group(2), sameMessage: true);
        continue;
      }
      final dated = _deadlineWords.hasMatch(text);
      // questions are not evidence; concrete dates and times are
      final score = shared / (1 + terms.length / 12) + (dated ? 2 : 0) - (text.trimRight().endsWith('?') ? 1 : 0);
      if (score > bestScore) {
        bestScore = score;
        best = Evidence(h, index, _clip(text, 40), when: when, who: m?.group(2));
        bestDated = dated;
      }
    }
    // Where the lecturer's message itself sits in the chat is evidence too,
    // unless the same day holds a concrete deadline.
    if (same != null && !bestDated) return same;
    if (best != null && bestScore > 0) return best;
    return same ?? best ?? Evidence(h, index, _clip(c.text, 40));
  }

  static String _clip(String t, int words) {
    final w = t.split(RegExp(r'\s+'));
    return w.length <= words ? t : '${w.take(words).join(' ')}…';
  }

  /// Ends the "makna" at one or two sentences, before any new line.
  static int? meaningCut(String raw) {
    final body = raw.replaceFirst(RegExp(r'^Makna tersirat:\s*'), '');
    final offset = raw.length - body.length;
    final nl = body.indexOf('\n');
    final ends = RegExp(r'[.!?](?=\s)').allMatches(body).toList();
    int? cut;
    if (nl > 0 && RegExp(r'[.!?]').hasMatch(body.substring(0, nl))) {
      cut = nl;
    } else if (ends.length >= 2) {
      cut = ends[1].end;
    }
    if (cut == null) return null;
    // "Dosen melakukan dua hal:" announces a list that the cut leaves out:
    // end at the sentence before it instead
    if (body.substring(0, cut).trimRight().endsWith(':')) {
      final before = ends.where((e) => e.end < cut!).toList();
      if (before.isNotEmpty) return offset + before.last.end;
    }
    return offset + cut;
  }

  // ---------------------------------------------------------------- FAQ

  AnswerSession ask(String question, {List<(String, String)> history = const [], bool forceWeb = false}) {
    final s = AnswerSession(question);
    _current = s;
    unawaited(_ask(s, question, history, forceWeb));
    return s;
  }

  Future<void> _ask(AnswerSession s, String q, List<(String, String)> history, bool forceWeb) async {
    try {
      s.hits = await app.kb.search(q, embedder: app.embReady ? app.embedder : null, k: app.settings.topK);
      final unknown = app.kb.retriever.unknownTerms(q);
      s.lowConfidence = !Retriever.confident(s.hits) || unknown.isNotEmpty;
      s.changed();
      if (s.phase == Phase.cancelled) return;

      if (forceWeb || (app.settings.webAgent && s.lowConfidence)) {
        s._set(Phase.web);
        s.web = await app.web.search(q, domain: app.kb.topTerms());
        s.agentTrace = [
          if (unknown.isNotEmpty) '“${unknown.join('”, “')}” tidak ada di materi',
          ...app.web.trace,
        ];
        // drop weak material hits when the web had to step in
        if (s.lowConfidence && s.web.isNotEmpty) {
          s.hits = s.hits
              .where((h) => h.coverage >= 0.67 || (unknown.isEmpty && (h.cosine ?? 0) >= 0.83))
              .toList();
        }
        s.changed();
      }
      if (s.phase == Phase.cancelled) return;

      if (!app.llmReady) {
        s.raw = _noModelAnswer(s);
        s._set(Phase.done);
        return;
      }

      final ctx = _contextBlock(s.hits, s.web, q);
      final hist = history.isEmpty
          ? const <(String, String)>[]
          : [
              for (final (u, a) in history.reversed.take(1))
                (u, a.split(RegExp(r'\s+')).take(60).join(' ')),
            ];
      final String user;
      final String prefix;
      if (ctx.isEmpty) {
        user = 'Kamu adalah Dosenator, asisten belajar mahasiswa. Jawab pertanyaan berikut dengan singkat, '
            'jelas, dan dalam bahasa Indonesia.\nPertanyaan: $q';
        prefix = '';
      } else if (s.hits.isEmpty) {
        // web only: the extracts are often English, and "beri contoh dari
        // materi" made the model quote them verbatim; ask for a paraphrase
        user = 'Sumber web:\n$ctx\n'
            'Pertanyaan mahasiswa: $q\n'
            'Jelaskan dalam bahasa Indonesia dengan kalimatmu sendiri, singkat: 2 sampai 3 kalimat, '
            'tanpa judul, daftar, atau kutipan. Pakai hanya isi sumber di atas.';
        prefix = 'Berdasarkan sumber web,';
      } else {
        user = 'Materi kuliah dan catatan kelas:\n$ctx\n'
            'Pertanyaan mahasiswa: $q\n'
            'Jawab dalam bahasa Indonesia, singkat: 2 sampai 4 kalimat, tanpa judul atau daftar panjang. '
            'Pakai hanya isi materi di atas dan beri contoh dari materi bila ada. '
            'Kalau materi tidak membahasnya, katakan terus terang.';
        prefix = s.web.isEmpty ? 'Berdasarkan materi,' : 'Berdasarkan materi dan sumber web,';
      }
      await _generate(s, RwkvPrompt.build(app.style, user: user, history: hist, answerPrefix: prefix), prefix,
          extraStops: const ['Pertanyaan mahasiswa:', 'Materi kuliah dan catatan kelas:', 'Sumber web:'],
          cutAt: conciseCut);
    } catch (e) {
      s.error = e.toString();
      s._set(Phase.error);
    }
  }

  String _noModelAnswer(AnswerSession s) {
    if (s.hits.isEmpty && s.web.isEmpty) {
      return 'Model RWKV-V7 belum dimuat dan belum ada materi yang cocok. '
          'Unduh model di tab Model, lalu upload materi di tab Konteks.';
    }
    final b = StringBuffer('Model RWKV-V7 belum dimuat, jadi ini potongan sumber yang paling relevan:\n');
    for (final h in s.hits.take(2)) {
      b.writeln('\n• ${h.chunk.source}: ${focus(h.chunk.text, s.input, 60)}');
    }
    for (final w in s.web.take(1)) {
      b.writeln('\n• Wikipedia (${w.title}): ${w.text.split(' ').take(60).join(' ')}');
    }
    return b.toString().trim();
  }

  // ------------------------------------------------------ Analisis Pesan

  AnswerSession analyze(String message) {
    final s = AnswerSession(message);
    _current = s;
    unawaited(_analyze(s, message));
    return s;
  }

  Future<void> _analyze(AnswerSession s, String msg) async {
    try {
      s.urgency = UrgencyAnalyzer.analyze(msg);
      s.changed();
      s.hits = await app.kb.search(msg, embedder: app.embReady ? app.embedder : null, k: app.settings.topK);
      s.evidence = [for (var i = 0; i < s.hits.length; i++) evidenceFor(s.hits[i], i + 1, msg)];
      s.changed();
      if (s.phase == Phase.cancelled) return;

      if (!app.llmReady) {
        s.raw = s.urgency!.fallbackMeaning();
        s._set(Phase.done);
        return;
      }
      // The message comes first and class notes only as background: with the
      // notes first, models describe the notes instead of the message. Models
      // under 1B are distracted by them altogether, so they get none.
      final small = (app.llmInfo?.nParams ?? 0) < 1000000000;
      final notes = [
        for (final e in s.evidence.where((e) => !e.sameMessage))
          '${e.who != null ? '${e.who} (${e.when}): ' : '(${e.hit.chunk.source}) '}${e.quote}',
      ];
      final user = StringBuffer()
        ..writeln('Pesan dosen di grup kelas: "${msg.replaceAll('\n', ' ')}"')
        ..write('Dalam 1-2 kalimat, jelaskan maksud sebenarnya pesan dosen ini bagi mahasiswa: '
            'apakah cuma basa-basi atau sebenarnya perintah, dan apa yang harus dilakukan.');
      if (notes.isNotEmpty && !small) {
        user.write('\nInfo latar dari chat kelas (pakai hanya jika berkaitan): ${notes.join(' | ')}');
      }
      const prefix = 'Makna tersirat: Pesan ini';
      s.echoOf = msg;
      await _generate(s, RwkvPrompt.build(app.style, user: user.toString(), answerPrefix: prefix), prefix,
          maxTokens: 120,
          extraStops: const ['Pesan dosen di grup kelas:', 'Info latar dari chat kelas'],
          cutAt: meaningCut);
      final m = RegExp(r'(urgensi|mendesak)[^.\n]{0,40}?(sedang\s*(–|-|hingga|sampai)\s*tinggi|rendah|sedang|tinggi)',
              caseSensitive: false)
          .firstMatch(s.text);
      if (m != null) {
        s.urgency = s.urgency!.blend(m.group(2));
        s.changed();
      }
    } catch (e) {
      s.error = e.toString();
      s._set(Phase.error);
    }
  }

  // ------------------------------------------------------------ shared

  /// Where a short FAQ answer should end: small models tend to follow a
  /// complete answer with an unrequested heading or list ("**Alasan:**",
  /// "1. ..."), or keep adding paragraphs. A list the answer announces with
  /// ":" is kept. Returns the cut position, or null to keep going.
  static int? conciseCut(String raw) {
    final block = RegExp(r'\n+[ \t]*(\*\*|#{1,4} |\d+[.)] |[-•*] )').firstMatch(raw);
    if (block != null) {
      final before = raw.substring(0, block.start).trimRight();
      if (before.endsWith(':')) {
        // keep a list that *is* the answer ("... mencakup:"), but not one
        // announced after the answer is already complete
        final ends = RegExp(r'[.!?](?=\s)').allMatches(before).toList();
        return ends.isEmpty ? null : ends.last.end;
      }
      if (RegExp(r'[.!?)"”]$').hasMatch(before)) return before.length;
    }
    for (final nl in RegExp(r'\n').allMatches(raw)) {
      final before = raw.substring(0, nl.start).trimRight();
      if (RegExp(r'[.!?]$').hasMatch(before) && RegExp(r'[.!?](\s|$)').allMatches(before).length >= 3) {
        return before.length;
      }
    }
    return null;
  }

  Future<void> _generate(AnswerSession s, String prompt, String prefix,
      {int? maxTokens, List<String> extraStops = const [], int? Function(String)? cutAt}) async {
    s.usedModel = true;
    s.raw = prefix.isEmpty ? '' : '$prefix ';
    s._set(Phase.prefill);
    app.busy++;
    try {
      final params = maxTokens == null ? app.settings.gen : app.settings.gen.copyWith(maxTokens: maxTokens);
      final stops = [...RwkvPrompt.stops(app.style), ...extraStops, 'Kamu adalah Dosenator'];
      var cut = false;
      await for (final e in app.llm.generate(prompt, params, stops)) {
        switch (e) {
          case GenPrefilled(:final promptTokens):
            s.promptTokens = promptTokens;
            if (s.phase != Phase.cancelled) s._set(Phase.generating);
          case GenText(:final text):
            if (cut) break;
            s.raw += (s.raw.endsWith(' ') && text.startsWith(' ')) ? text.substring(1) : text;
            final at = cutAt?.call(s.raw);
            if (at != null) {
              cut = true;
              s.raw = s.raw.substring(0, at);
              app.llm.cancel();
            }
            s.changed();
          case GenDone(:final stats):
            s.stats = cut
                ? GenStats(
                    promptTokens: stats.promptTokens,
                    promptMs: stats.promptMs,
                    genTokens: stats.genTokens,
                    genMs: stats.genMs,
                    stopReason: 'stop')
                : stats;
            s._set(s.stats!.stopReason == 'cancel' ? Phase.cancelled : Phase.done);
          case GenFailed(:final message):
            s.error = message;
            s._set(Phase.error);
        }
      }
    } finally {
      app.busy--;
    }
  }
}
