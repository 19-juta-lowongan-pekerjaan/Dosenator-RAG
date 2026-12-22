// End-to-end check of the RAG pipeline with the real native engine.
// Runs only when the engine library and models are given:
//   $env:DOSENATOR_LLM_LIB="...\dosenator_llm.dll"; $env:DOSENATOR_MODELS="...\models"
//   $env:DOSENATOR_LLM="rwkv7-g1n-1.5b-Q4_K_M.gguf"; flutter test test/pipeline_test.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:dosenator/rag/chunk.dart';
import 'package:dosenator/services/app_state.dart';
import 'package:dosenator/services/assistant.dart';
import 'package:dosenator/services/knowledge_base.dart';
import 'package:dosenator/services/model_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AnswerSession> _wait(AnswerSession s) async {
  while (s.running) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return s;
}

void main() {
  final lib = Platform.environment['DOSENATOR_LLM_LIB'];
  final models = Platform.environment['DOSENATOR_MODELS'];
  final llmFile = Platform.environment['DOSENATOR_LLM'] ?? 'rwkv7-g1d-0.4b-Q8_0.gguf';
  final skip = lib == null || models == null ? 'set DOSENATOR_LLM_LIB and DOSENATOR_MODELS' : null;

  test('ask + analyze with RWKV-V7 and e5 on device engine', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = await Directory.systemTemp.createTemp('dz');
    final app = AppState()
      ..modelsDir = Directory(models!)
      ..kb = KnowledgeBase(Directory('${tmp.path}/kb'));
    app.settings.webAgent = false;
    app.settings.maxTokens = 160;

    final e5 = File('$models/${embeddingModel.file}');
    if (e5.existsSync()) await app.loadEmbedder();
    await app.loadLlm(llmFile);
    expect(app.llmReady, isTrue, reason: app.llmError);
    print('LLM: ${app.llmInfo!.desc} · style ${app.style} · state ${formatBytes(app.rwkvStateBytes)} · emb ${app.embReady}');

    final modul2 = [
      'Paradigma penelitian adalah cara pandang atau kerangka berpikir peneliti dalam memahami fenomena dan '
          'memilih metode. Paradigma positivistik memandang realitas sebagai sesuatu yang objektif dan terukur, '
          'sehingga melahirkan penelitian kuantitatif dengan angka dan uji statistik.',
      'Paradigma interpretif memandang realitas sebagai hasil konstruksi sosial, sehingga peneliti berusaha '
          'memahami makna dari sudut pandang partisipan. Paradigma ini melahirkan penelitian kualitatif seperti '
          'wawancara mendalam dan observasi. Etika penelitian mencakup persetujuan partisipan (informed consent), '
          'kerahasiaan data, dan kejujuran dalam melaporkan hasil.',
    ];
    await app.kb.addDocument(
      KDoc(id: 'm2', title: 'Modul 2 Paradigma & Etika Penelitian', kind: DocKind.materi, added: DateTime.now()),
      Chunker.pages('m2', 'Modul 2 Paradigma & Etika Penelitian', modul2),
      embedder: app.embReady ? app.embedder : null,
      embedderName: embeddingModel.id,
    );
    await app.kb.addDocument(
      KDoc(id: 'c1', title: 'Chat', kind: DocKind.chat, added: DateTime.now()),
      [
        KChunk(id: 'c1#0', docId: 'c1', kind: DocKind.chat, source: 'Chat grup · 21 Sep 2026',
            text: '[12.21] KETUA_KELAS (tugas): Info tugas pertemuan 2: buat 1 slide bagan, minimal 7-8 keywords, '
                'dikumpulkan paling lambat Jumat 26 September jam 23.59.'),
      ],
      embedder: app.embReady ? app.embedder : null,
      embedderName: embeddingModel.id,
    );

    final a = Assistant(app);
    for (final q in [
      'Paradigma penelitian itu apa sih?',
      'Paradigma interpretif cocok untuk penelitian apa?',
      'Kapan tugas pertemuan 2 dikumpulkan?',
    ]) {
      final s = await _wait(a.ask(q));
      print('\nQ: $q\nsources: ${s.hits.map((h) => '${h.chunk.source} ${h.score.toStringAsFixed(2)}').join(' | ')}'
          '\nA: ${s.text}\n[${s.stats?.promptTokens} prompt tok, ${s.stats?.genTps.toStringAsFixed(1)} t/s, ${s.stats?.stopReason}]');
      expect(s.phase, Phase.done);
      expect(s.text, isNotEmpty);
    }
    expect((await _wait(a.ask('Paradigma interpretif cocok untuk penelitian apa?'))).hits.first.chunk.source,
        contains('Modul 2'));

    final an = await _wait(a.analyze('Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.'));
    print('\nANALISIS: ${an.urgency!.level} (${an.urgency!.score}) deadlines=${an.urgency!.deadlines}\n${an.text}');
    for (final e in an.evidence) {
      print('  bukti [${e.index}] ${e.when ?? e.hit.chunk.source} ${e.who ?? ''}: ${e.sameMessage ? '(pesan ini)' : e.quote}');
    }
    expect(an.phase, Phase.done);

    // cancel during generation
    final c = a.ask('Jelaskan panjang lebar tentang etika penelitian beserta contohnya.');
    while (c.phase != Phase.generating) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    a.cancel();
    await _wait(c);
    expect(c.phase, Phase.cancelled);

    await app.llm.dispose();
    await app.embedder.dispose();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));
}
