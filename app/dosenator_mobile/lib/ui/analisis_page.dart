// Tab 1 — Analisis Pesan: hidden meaning, urgency estimate and evidence for
// a lecturer's message (slides 00 & 05).
import 'package:flutter/material.dart';

import '../main.dart';
import '../rag/chunk.dart';
import '../nlp/urgency.dart';
import '../services/assistant.dart';
import 'theme.dart';
import 'widgets.dart';

const _examples = [
  'Coba dicek lagi ya bagian metodologinya, nanti kita bahas sekilas sebelum dikumpulkan.',
  'Tugas wajib dikumpulkan besok paling lambat jam 23.59, yang terlambat tidak akan diterima.',
  'Acuannya sudah saya bagikan melalui chat sebelumnya. Silakan dicek dan dipelajari kembali.',
  'Sekadar info, kelas minggu depan online via Zoom.',
];

class AnalisisPage extends StatefulWidget {
  const AnalisisPage({super.key, required this.onGoTo});
  final void Function(int) onGoTo;
  @override
  State<AnalisisPage> createState() => _AnalisisPageState();
}

class _AnalisisPageState extends State<AnalisisPage> {
  final _ctrl = TextEditingController();
  final List<AnswerSession> _results = [];
  final _latest = GlobalKey(); // newest result card, scrolled into view on run

  void _run() {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    FocusScope.of(context).unfocus();
    final a = AppScope.assistantOf(context);
    final busy = _results.isNotEmpty && _results.first.running;
    if (busy) return;
    final s = a.analyze(t)..addListener(_onSession);
    setState(() => _results.insert(0, s));
    // On a phone the card starts below the fold: bring it up so the urgency
    // and the streamed meaning are visible without scrolling by hand.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _latest.currentContext;
      if (c != null && c.mounted) {
        Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
      }
    });
  }

  bool _wasRunning = false;

  /// The button row lives in this page, not in the result card: rebuild when
  /// the newest analysis starts or stops, or "Stop" stays up after the end.
  void _onSession() {
    if (!mounted) return;
    final r = _results.isNotEmpty && _results.first.running;
    if (r != _wasRunning) setState(() => _wasRunning = r);
  }

  @override
  void dispose() {
    for (final r in _results) {
      r.removeListener(_onSession);
    }
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final running = _results.isNotEmpty && _results.first.running;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Kicker('Analisis pesan dosen', color: C.amber),
            const SizedBox(height: 6),
            const Text('Nggak salah tangkap maksud',
                style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'Tempel pesan dosen dari grup atau chat pribadi. Dosenator membaca makna tersiratnya, '
              'memperkirakan urgensi, dan menunjukkan bukti dari materi & riwayat chat.',
              style: TextStyle(color: C.slate300, fontSize: 13, height: 1.5),
            ),
            if (!app.llmReady) ...[
              const SizedBox(height: 10),
              InkWell(
                onTap: () => widget.onGoTo(3),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                  decoration: BoxDecoration(color: C.slate800, borderRadius: BorderRadius.circular(12)),
                  child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.info_outline, size: 15, color: C.amber),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text('Model belum dimuat — analisis memakai aturan NLP saja. Ketuk untuk unduh model.',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.amber, height: 1.35)),
                    ),
                  ]),
                ),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _ctrl,
          minLines: 3,
          maxLines: 7,
          textInputAction: TextInputAction.newline,
          decoration: const InputDecoration(hintText: 'Paste pesan dosen di sini…'),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _examples.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) => ActionChip(
              label: Text(_examples[i].length > 34 ? '${_examples[i].substring(0, 32)}…' : _examples[i]),
              onPressed: () => setState(() => _ctrl.text = _examples[i]),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: running ? null : _run,
              icon: const Icon(Icons.psychology_alt_rounded, size: 18),
              label: const Text('Analisis Pesan'),
            ),
          ),
          if (running) ...[
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => AppScope.assistantOf(context).cancel(),
              icon: const Icon(Icons.stop_rounded, size: 18),
              label: const Text('Stop'),
            ),
          ],
        ]),
        for (final (i, r) in _results.indexed) ...[
          const SizedBox(height: 18),
          _ResultCard(key: i == 0 ? _latest : ValueKey(r), session: r, model: app.llmInfo?.desc),
        ],
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({super.key, required this.session, this.model});
  final AnswerSession session;
  final String? model;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final s = session;
        final u = s.urgency;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          UserBubble(label: 'Pesan dosen di-paste', text: '“${s.input}”'),
          const SizedBox(height: 8),
          DosenatorBubble(
            footer: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PhaseLine(s),
              if (!s.running)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(statsLine(s, model), style: const TextStyle(fontSize: 10.5, color: C.slate500)),
                ),
            ]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (u != null) _UrgencyRow(u),
              const SizedBox(height: 8),
              if (s.error != null)
                Text('Gagal: ${s.error}', style: const TextStyle(color: C.red, fontSize: 13))
              else if (s.text.isNotEmpty || !s.running)
                MdText('**Makna:** ${s.text.replaceFirst(RegExp(r'^Makna tersirat:\s*'), '').replaceAll(RegExp(r'\*\*'), '')}',
                    cursor: s.phase == Phase.generating),
              if (u != null && (u.actions.isNotEmpty || u.deadlines.isNotEmpty)) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final a in u.actions) Pill('Tindakan: $a', bg: C.slate800, fg: C.green, icon: Icons.task_alt),
                  for (final d in u.deadlines) Pill('Tenggat: $d', bg: C.slate800, fg: C.amber, icon: Icons.schedule),
                ]),
              ],
              if (s.evidence.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Bukti:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                const SizedBox(height: 6),
                for (final e in s.evidence) _EvidenceTile(e),
              ],
            ]),
          ),
          if (u != null && u.signals.isNotEmpty) _Signals(u),
        ]);
      },
    );
  }
}

class _UrgencyRow extends StatelessWidget {
  const _UrgencyRow(this.u);
  final UrgencyResult u;
  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Pill('⚠️ Urgensi: ${u.level}', bg: C.amber100, fg: C.amber700),
        const SizedBox(width: 8),
        Text('${u.score}/100', style: const TextStyle(color: C.slate400, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: LinearProgressIndicator(
          value: u.score / 100,
          minHeight: 6,
          backgroundColor: C.slate700,
          color: C.urgency(u.score),
        ),
      ),
      if (u.hiddenInstruction != null) ...[
        const SizedBox(height: 8),
        Text('Terdeteksi: ${u.hiddenInstruction}',
            style: const TextStyle(color: C.sky300, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ],
    ]);
  }
}

class _Signals extends StatelessWidget {
  const _Signals(this.u);
  final UrgencyResult u;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Sinyal NLP yang dipakai menghitung urgensi',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: C.slate600)),
            children: [
              for (final sig in u.signals)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(_icon(sig.kind), size: 18, color: C.slate500),
                  title: Text(sig.label, style: const TextStyle(fontSize: 13)),
                  trailing: Text(sig.weight > 0 ? '+${sig.weight}' : '${sig.weight}',
                      style: TextStyle(fontWeight: FontWeight.w800, color: sig.weight > 0 ? C.amber700 : C.green600)),
                ),
              if (u.actions.isNotEmpty)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.task_alt, size: 18, color: C.slate500),
                  title: Text('kata kerja perintah: ${u.actions.join(', ')}', style: const TextStyle(fontSize: 13)),
                  trailing: Text('+${(u.actions.length * 6).clamp(0, 18)}',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: C.amber700)),
                ),
            ],
          ),
        ),
      );

  static IconData _icon(String kind) => switch (kind) {
        'waktu' => Icons.schedule,
        'tegas' => Icons.priority_high_rounded,
        'konsekuensi' => Icons.gavel_rounded,
        'tersirat' => Icons.visibility_rounded,
        _ => Icons.info_outline,
      };
}

class _EvidenceTile extends StatelessWidget {
  const _EvidenceTile(this.e);
  final Evidence e;
  @override
  Widget build(BuildContext context) {
    final chat = e.hit.chunk.kind == DocKind.chat;
    final where = chat && e.when != null ? 'Chat grup · ${e.when}' : e.hit.chunk.source;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => showHit(context, e.hit, e.index),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: C.slate800,
            borderRadius: BorderRadius.circular(10),
            border: const Border(left: BorderSide(color: C.sky, width: 3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(chat ? Icons.forum_rounded : Icons.menu_book_rounded, size: 13, color: C.sky),
              const SizedBox(width: 5),
              Expanded(
                child: Text('[${e.index}] $where${e.who != null ? ' · ${e.who}' : ''}',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: C.sky)),
              ),
            ]),
            const SizedBox(height: 3),
            Text(
              e.sameMessage
                  ? 'Pesan ini tercatat di riwayat chat grup${e.who == null ? '' : ', dikirim ${e.who}'}.'
                  : '“${e.quote}”',
              style: const TextStyle(fontSize: 12.5, height: 1.45, color: C.slate300),
            ),
          ]),
        ),
      ),
    );
  }
}
