// ignore_for_file: avoid_print
// Smoke test of the native RWKV-V7 engine without the Flutter UI.
//
//   dart run tool/engine_smoke.dart <engine.dll|.so> <rwkv7.gguf> [embedding.gguf] [classic|nas]
import 'dart:io';

import 'package:dosenator/engine/native_engine.dart';
import 'package:dosenator/engine/prompt_format.dart';
import 'package:dosenator/engine/text_stream.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: engine_smoke <lib> <model.gguf> [embed.gguf] [classic|nas]');
    exit(2);
  }
  final lib = args[0];
  final style = args.length > 3 && args[3] == 'nas' ? PromptStyle.nas : PromptStyle.classic;

  final llm = NativeEngine(libPath: lib);
  final sw = Stopwatch()..start();
  final info = await llm.load(args[1], nCtx: 4096, threads: 4);
  print('loaded in ${sw.elapsedMilliseconds} ms: ${info.json}');
  print('system: ${info.systemInfo}');

  final prompts = [
    RwkvPrompt.build(style, user: 'Apa itu paradigma penelitian? Jawab singkat dalam bahasa Indonesia.'),
    RwkvPrompt.build(style,
        system: 'Kamu adalah Dosenator, asisten mahasiswa. Jawab hanya berdasarkan konteks.',
        user: 'Konteks:\n[1] Modul 2 hlm 3: Paradigma penelitian adalah cara pandang peneliti '
            'dalam memahami fenomena. Paradigma positivistik melahirkan penelitian kuantitatif, '
            'sedangkan paradigma interpretif melahirkan penelitian kualitatif.\n\n'
            'Pertanyaan: Paradigma interpretif cocok untuk penelitian apa?'),
    RwkvPrompt.build(style,
        user: 'Pesan dosen: "Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan."\n'
            'Jelaskan makna tersirat pesan ini dan seberapa mendesak.',
        answerPrefix: 'Makna:'),
  ];

  for (final p in prompts) {
    print('\n===== PROMPT =====\n$p');
    print('----- OUTPUT -----');
    final out = StringBuffer();
    await for (final e in llm.generate(p, const GenParams(maxTokens: 160), RwkvPrompt.stops(style))) {
      switch (e) {
        case GenPrefilled():
          break;
        case GenText(:final text):
          out.write(text);
          stdout.write(text);
        case GenDone(:final stats):
          print('\n[prompt ${stats.promptTokens} tok @ ${stats.prefillTps.toStringAsFixed(1)} t/s, '
              'gen ${stats.genTokens} tok @ ${stats.genTps.toStringAsFixed(1)} t/s, stop=${stats.stopReason}]');
        case GenFailed(:final message):
          print('\n[FAILED] $message');
      }
    }
    print('cleaned: ${cleanAnswer(out.toString())}');
  }

  // cancellation check
  final cancelStream = llm.generate(prompts[0], const GenParams(maxTokens: 400), RwkvPrompt.stops(style));
  var n = 0;
  await for (final e in cancelStream) {
    if (e is GenText && ++n == 5) llm.cancel();
    if (e is GenDone) print('\ncancel test: stop=${e.stats.stopReason} after ${e.stats.genTokens} tokens');
  }

  if (args.length > 2 && args[2].isNotEmpty) {
    final emb = NativeEngine(libPath: lib);
    final ei = await emb.load(args[2], embedding: true, threads: 4);
    print('\nembedder: ${ei.json}');
    final q = await emb.embed('query: apa itu paradigma penelitian');
    final pos = await emb.embed('passage: Paradigma penelitian adalah cara pandang peneliti terhadap fenomena.');
    final neg = await emb.embed('passage: Mahasiswa izin tidak hadir karena sakit demam.');
    double dot(List<double> a, List<double> b) {
      var s = 0.0;
      for (var i = 0; i < a.length; i++) {
        s += a[i] * b[i];
      }
      return s;
    }

    print('dim=${q.length} cos(q,pos)=${dot(q, pos).toStringAsFixed(3)} cos(q,neg)=${dot(q, neg).toStringAsFixed(3)}');
    await emb.dispose();
  }
  await llm.dispose();
  exit(0);
}
