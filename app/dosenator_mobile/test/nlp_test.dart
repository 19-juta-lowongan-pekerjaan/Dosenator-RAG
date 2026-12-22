import 'dart:convert';

import 'package:dosenator/engine/prompt_format.dart';
import 'package:dosenator/engine/text_stream.dart';
import 'package:dosenator/nlp/text_utils.dart';
import 'package:dosenator/nlp/urgency.dart';
import 'package:dosenator/nlp/wa_parser.dart';
import 'package:dosenator/rag/chunk.dart';
import 'package:dosenator/rag/retriever.dart';
import 'package:dosenator/services/assistant.dart';
import 'package:dosenator/services/importers.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic export (made-up names and numbers) in the Android/US format.
const _chat = '''
9/14/26, 7:36 AM - Budi Santoso created group "Metlit Kelas A"
9/14/26, 10:20 AM - Messages and calls are end-to-end encrypted.
9/14/26, 10:21 AM - Pak Hendra Dosen: Selamat pagi, modul pertemuan 1 sudah saya bagikan ya. Silakan dipelajari.
9/14/26, 10:25 AM - Budi Santoso (Ketua Kelas): 📢 *Info Tugas Pertemuan 2*
Buat 1 slide bagan, minimal 7-8 keywords. Dikumpulkan paling lambat Jumat jam 23.59 ya
9/15/26, 8:01 AM - ~ Citra Lestari: Izin pak, saya tidak dapat mengikuti kelas hari ini karena sakit. NIM 41524010999
9/15/26, 8:05 AM - Dodi: <Media omitted>
9/15/26, 8:06 AM - Dodi: This message was deleted
9/15/26, 9:00 AM - Dodi: Pa kapan uts nya? hub aja Citra di 0812-3456-7890
9/16/26, 1:00 PM - Pak Hendra Dosen: Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.
''';

void main() {
  group('WhatsApp parser', () {
    final r = WaParser.parse(_chat);

    test('parses, filters system/media/deleted messages', () {
      expect(r.stats['sistem'], 2);
      expect(r.stats['dihapus'], 1);
      expect(r.stats['media'], 1);
      expect(r.messages.length, 5);
      expect(r.messages.first.time, DateTime(2026, 9, 14, 10, 21));
      expect(r.messages[1].text, contains('Dikumpulkan paling lambat')); // multi-line joined
    });

    test('anonymises names, phones and NIM', () {
      final all = r.messages.map((m) => '${m.role}: ${m.text}').join('\n');
      expect(all, isNot(contains('Citra')));
      expect(all, isNot(contains('Hendra')));
      expect(all, isNot(contains('0812')));
      expect(all, isNot(contains('41524010999')));
      expect(all, contains('[NO_HP]'));
      expect(all, contains('[NIM]'));
      expect(r.messages.first.role, 'DOSEN');
      expect(r.messages[1].role, 'KETUA_KELAS');
      expect(r.messages[2].role, startsWith('MHS_'));
    });

    test('normalises slang and WA formatting, labels message type', () {
      final dodi = r.messages.firstWhere((m) => m.text.contains('uts'));
      expect(dodi.text, startsWith('Pak kapan uts'));
      expect(dodi.text, contains('saja'));
      expect(r.messages[1].text, isNot(contains('*')));
      expect(r.messages[2].jenis, 'izin');
      expect(r.messages[1].jenis, 'tugas');
      expect(dodi.jenis, 'pengumuman');
    });

    test('day-first exports are detected', () {
      final id = WaParser.parse('21/09/26 12.21 - Andi: halo semua\n22/09/26 08.00 - Andi: besok kuis');
      expect(id.messages.first.time, DateTime(2026, 9, 21, 12, 21));
    });

    test('user role overrides win', () {
      final o = WaParser.parse(_chat, roleOverrides: {'Dodi': 'DOSEN'});
      expect(o.messages.firstWhere((m) => m.text.contains('uts')).role, 'DOSEN');
    });
  });

  group('urgency', () {
    test('slide 05 example reads as Sedang–Tinggi with a hidden revision request', () {
      final u = UrgencyAnalyzer.analyze(
          'Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.');
      expect(u.level, 'Sedang–Tinggi');
      expect(u.hiddenInstruction, contains('revisi'));
      expect(u.actions, containsAll(['mengecek ulang', 'mengumpulkan']));
    });

    test('hard deadline with consequence is Tinggi, plain info is Rendah', () {
      expect(
          UrgencyAnalyzer.analyze('Tugas wajib dikumpulkan hari ini paling lambat jam 23.59, '
                  'yang terlambat tidak akan diterima.')
              .level,
          'Tinggi');
      expect(UrgencyAnalyzer.analyze('Sekadar info, materi minggu lalu ada di drive.').level, 'Rendah');
    });
  });

  group('text stream', () {
    test('utf8 split across tokens', () {
      final s = Utf8Stream();
      final bytes = utf8.encode('é😀');
      expect(s.add(bytes.sublist(0, 1)), '');
      expect(s.add(bytes.sublist(1, 3)), 'é');
      expect(s.add(bytes.sublist(3)), '😀');
    });

    test('stop strings are never shown', () {
      final m = StopMatcher(['\n\nUser:']);
      final out = StringBuffer()
        ..write(m.push('Jawaban'))
        ..write(m.push(' selesai.\n'))
        ..write(m.push('\nUs'))
        ..write(m.push('er: lagi'));
      expect(out.toString(), 'Jawaban selesai.');
      expect(m.stopped, isTrue);
    });

    test('reasoning blocks are removed', () {
      expect(cleanAnswer('>\nHalo'), 'Halo');
      expect(cleanAnswer('<think>hmm</think>Jawab'), 'Jawab');
    });

    test('prompt formats', () {
      expect(RwkvPrompt.build(PromptStyle.classic, user: 'Hai\n\nkamu'),
          'User: Hai\nkamu\n\nAssistant: <think></think');
      expect(RwkvPrompt.build(PromptStyle.nas, user: 'Hai', answerPrefix: 'Jawab:'),
          'User✿Hai✿\nBot✿<think></think>Jawab:');
    });
  });

  group('rag', () {
    test('chunking keeps page ranges and overlap', () {
      final pages = List.generate(3, (p) => List.generate(150, (i) => 'kata${p}_$i').join(' '));
      final cs = Chunker.pages('d1', 'Modul 2 Paradigma & Etika Penelitian', pages);
      expect(cs.length, 3);
      expect(cs.first.source, 'Modul 2 · hlm. 1–2');
      final firstWords = cs.first.text.split(' ');
      expect(cs[1].text.split(' ').first, firstWords[firstWords.length - Chunker.overlapWords]);
    });

    test('BM25 finds the right chunk with stemming', () {
      final chunks = [
        KChunk(id: 'a', docId: 'd', kind: DocKind.materi, source: 'Modul 2 · hlm. 3',
            text: 'Paradigma penelitian adalah cara pandang peneliti dalam memahami fenomena.'),
        KChunk(id: 'b', docId: 'd', kind: DocKind.materi, source: 'Modul 3 · hlm. 1',
            text: 'Desain penelitian eksperimen membutuhkan kelompok kontrol.'),
        KChunk(id: 'c', docId: 'c', kind: DocKind.chat, source: 'Chat grup · 15 Sep 2026',
            text: '[08.01] MHS_01 (izin): izin tidak dapat mengikuti kelas karena sakit'),
      ];
      final r = Retriever(chunks);
      final hits = r.search('apa yang dimaksud dengan paradigma dalam meneliti?');
      expect(hits.first.chunk.id, 'a');
      expect(r.search('kelompok kontrol', kinds: {DocKind.chat}), isEmpty);
    });

    test('keywords drop question words', () {
      expect(keywords('Jelaskan apa itu paradigma penelitian positivistik?'),
          ['paradigma', 'penelitian', 'positivistik']);
    });
  });

  group('prompt context', () {
    test('focus keeps the sentences that match the question', () {
      final text = List.generate(20, (i) => 'Kalimat pengisi nomor $i tentang hal lain.').join(' ') +
          ' Paradigma interpretif melahirkan penelitian kualitatif.';
      final f = Assistant.focus(text, 'paradigma interpretif', 20);
      expect(f, contains('Paradigma interpretif melahirkan penelitian kualitatif.'));
      expect(f.split(' ').length, lessThan(45));
    });

    test('echo of the analysed message is removed', () {
      const msg = 'Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.';
      final out = AnswerSession.removeEcho(
          'Makna tersirat: dosen minta revisi metodologi.\n**Pesan:** "Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas."',
          msg);
      expect(out, 'Makna tersirat: dosen minta revisi metodologi.');
    });
  });

  test('file names become readable titles', () {
    expect(Importers.prettyTitle('modul2_paradigma-penelitian.pdf'), 'Modul 2 paradigma penelitian');
    expect(Importers.prettyTitle('RPS Metlit.PDF'), 'RPS Metlit');
    expect(shortTitle(Importers.prettyTitle('modul2_sintetis.pdf')), 'Modul 2');
  });

  test('concise FAQ answers stop before unrequested lists', () {
    const a = 'Berdasarkan materi, paradigma interpretif cocok untuk penelitian kualitatif.\n**Alasan:**\n1. ';
    expect(a.substring(0, Assistant.conciseCut(a)!), endsWith('kualitatif.'));
    const listed = 'Berdasarkan materi, etika penelitian mencakup:\n1. Informed consent.\n2. Kerahasiaan data.\n3. ';
    expect(Assistant.conciseCut(listed), isNull);
    const extra = 'Berdasarkan materi, dikumpulkan Jumat 26 September. Materi akan berisi:\n1. Tugas';
    expect(extra.substring(0, Assistant.conciseCut(extra)!), endsWith('26 September.'));
    const long = 'Satu. Dua. Tiga.\nEmpat berikutnya';
    expect(long.substring(0, Assistant.conciseCut(long)!), 'Satu. Dua. Tiga.');
    expect(Assistant.conciseCut('Berdasarkan materi, jawabannya A. Lalu B.'), isNull);
  });

  test('answers cut by the token limit end on a full sentence', () {
    expect(AnswerSession.trimToSentence('Jawaban pertama lengkap.\n- Poin satu.\n3.'), 'Jawaban pertama lengkap.\n- Poin satu.');
    expect(AnswerSession.trimToSentence('Kalimat satu. Kalimat dua yang panjang sekali dan belum selesai karena'),
        'Kalimat satu. Kalimat dua yang panjang sekali dan belum selesai karena…');
  });

  test('analysis evidence quotes the deadline line, not the message itself', () {
    const msg = 'Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.';
    final chunk = KChunk(
      id: 'c#0',
      docId: 'c',
      kind: DocKind.chat,
      source: 'Chat grup · 15 Sep 2026',
      text: '[08.05] DOSEN (materi): Selamat pagi, materi pertemuan 2 sudah diunggah.\n'
          '[09.30] KETUA_KELAS (tugas): Info tugas pertemuan 2: dikumpulkan paling lambat Jumat 26 September jam 23.59.\n'
          '[13.40] DOSEN (tugas): $msg',
    );
    final e = Assistant.evidenceFor(Hit(chunk, 1, bm25: 1, coverage: 1), 1, msg);
    expect(e.quote, contains('paling lambat Jumat 26 September'));
    expect(e.who, 'KETUA_KELAS');
    expect(e.when, '15 Sep 2026, 09.30');

    // a student's question about the deadline is not the evidence
    final q = KChunk(
      id: 'c#1',
      docId: 'c',
      kind: DocKind.chat,
      source: 'Chat grup · 15 Sep 2026',
      text: '[09.12] MHS_01 (tugas): pak, tugasnya dikumpul kapan ya?\n'
          '[09.30] KETUA_KELAS (tugas): Info tugas pertemuan 2: buat 1 slide bagan, minimal 7-8 keywords, '
          'dikumpulkan paling lambat Jumat 26 September jam 23.59.',
    );
    expect(Assistant.evidenceFor(Hit(q, 1), 1, msg).who, 'KETUA_KELAS');

    // the message itself, when the day has no concrete deadline
    final day = KChunk(
      id: 'c#2',
      docId: 'c',
      kind: DocKind.chat,
      source: 'Chat grup · 16 Sep 2026',
      text: '[13.40] DOSEN (tugas): $msg\n[13.45] MHS_01 (lainnya): siap pak, nanti saya perbaiki.',
    );
    final d = Assistant.evidenceFor(Hit(day, 1), 1, msg);
    expect(d.sameMessage, isTrue);
    expect(d.who, 'DOSEN');
  });

  test('meaning stops after two sentences or a line break', () {
    const a = 'Makna tersirat: Dosen minta metodologi direvisi. Ini perintah halus. Kalimat ketiga.';
    expect(a.substring(0, Assistant.meaningCut(a)!), endsWith('perintah halus.'));
    const b = 'Makna tersirat: Dosen minta revisi.\nSebaiknya';
    expect(b.substring(0, Assistant.meaningCut(b)!), 'Makna tersirat: Dosen minta revisi.');
    expect(Assistant.meaningCut('Makna tersirat: Dosen minta'), isNull);
    // seen on the phone: the cut fell right after a sentence announcing a list
    const c = 'Makna tersirat: Pesan ini bukan cuma perintah. Dosen melakukan dua hal:\n1. Menegaskan';
    expect(c.substring(0, Assistant.meaningCut(c)!), 'Makna tersirat: Pesan ini bukan cuma perintah.');
  });

  test('a term the material never mentions lowers confidence', () {
    final r = Retriever(Chunker.pages('m', 'Modul 2', [
      'Paradigma interpretif melahirkan penelitian kualitatif. Data dikumpulkan dengan wawancara.',
    ]));
    expect(r.unknownTerms('Apa itu triangulasi data?'), ['triangulasi']);
    expect(r.unknownTerms('Paradigma penelitian itu apa sih?'), isEmpty);
    expect(r.unknownTerms('Apa beda penelitian kualitatif dan kuantitatif?'), ['kuantitatif']);
  });
}
