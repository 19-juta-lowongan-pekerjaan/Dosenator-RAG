// Tab 2 — Tanya Materi (FAQ): answers grounded in the uploaded material,
// with sources; the web agent steps in when the material is not enough.
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/assistant.dart';
import 'theme.dart';
import 'widgets.dart';

const _suggestions = [
  'Paradigma penelitian itu apa sih?',
  'Apa beda penelitian kuantitatif dan kualitatif?',
  'Kapan tugas terakhir dikumpulkan?',
  'Apa saja etika dalam penelitian?',
];

class TanyaPage extends StatefulWidget {
  const TanyaPage({super.key, required this.onGoTo});
  final void Function(int) onGoTo;
  @override
  State<TanyaPage> createState() => _TanyaPageState();
}

class _TanyaPageState extends State<TanyaPage> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final List<AnswerSession> _chat = [];
  bool _forceWeb = false;

  bool get _running => _chat.isNotEmpty && _chat.last.running;

  void _send([String? text]) {
    final q = (text ?? _ctrl.text).trim();
    if (q.isEmpty || _running) return;
    _ctrl.clear();
    final history = [
      for (final s in _chat)
        if (s.phase == Phase.done && s.text.isNotEmpty) (s.input, s.text),
    ];
    final s = AppScope.assistantOf(context).ask(q, history: history, forceWeb: _forceWeb);
    s.addListener(_follow);
    setState(() => _chat.add(s));
    _follow();
  }

  void _follow() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
      }
    });
  }

  @override
  void dispose() {
    for (final s in _chat) {
      s.removeListener(_follow);
    }
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(children: [
      Expanded(
        child: _chat.isEmpty
            ? ListView(padding: const EdgeInsets.all(16), children: [
                const SizedBox(height: 12),
                EmptyHint(
                  icon: Icons.school_rounded,
                  title: 'Tanya materi kapan saja',
                  text: app.kb.isEmpty
                      ? 'Belum ada materi. Upload modul PDF atau chat grup di tab Konteks supaya jawaban '
                          'dijangkar ke materi dosen dan menyebut sumbernya.'
                      : 'Jawaban dicari dulu di ${app.kb.docs.length} dokumen (${app.kb.chunks.length} potongan) '
                          'yang sudah kamu upload, lalu di web kalau perlu.',
                ),
                const SizedBox(height: 8),
                Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                  for (final q in _suggestions) ActionChip(label: Text(q), onPressed: () => _send(q)),
                ]),
              ])
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                itemCount: _chat.length,
                itemBuilder: (_, i) => _Turn(session: _chat[i], model: app.llmInfo?.desc),
              ),
      ),
      _InputBar(
        controller: _ctrl,
        running: _running,
        forceWeb: _forceWeb,
        canClear: _chat.isNotEmpty && !_running,
        onToggleWeb: () => setState(() => _forceWeb = !_forceWeb),
        onSend: _send,
        onStop: () => AppScope.assistantOf(context).cancel(),
        onClear: () => setState(() => _chat.clear()),
      ),
    ]);
  }
}

class _Turn extends StatelessWidget {
  const _Turn({required this.session, this.model});
  final AnswerSession session;
  final String? model;
  @override
  Widget build(BuildContext context) {
    final s = session;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        UserBubble(label: 'Pertanyaan materi (FAQ)', text: s.input),
        const SizedBox(height: 8),
        DosenatorBubble(
          footer: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SourcesRow(s),
            if (s.agentTrace.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.travel_explore_rounded, size: 13, color: C.slate400),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text('AI Agent: ${s.agentTrace.join(' → ')}',
                        style: const TextStyle(fontSize: 11, color: C.slate400, height: 1.4)),
                  ),
                ]),
              ),
            if (s.lowConfidence && !s.running && s.web.isEmpty && s.hits.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Kemiripan dengan materi rendah — cek ulang jawabannya.',
                    style: TextStyle(fontSize: 11, color: C.amber)),
              ),
            PhaseLine(s),
            if (!s.running)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  s.phase == Phase.cancelled ? 'Dihentikan · ${statsLine(s, model)}' : statsLine(s, model),
                  style: const TextStyle(fontSize: 10.5, color: C.slate500),
                ),
              ),
          ]),
          child: s.error != null
              ? Text('Gagal: ${s.error}', style: const TextStyle(color: C.red, fontSize: 13))
              : MdText(s.text, cursor: s.phase == Phase.generating),
        ),
      ]),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.running,
    required this.forceWeb,
    required this.canClear,
    required this.onToggleWeb,
    required this.onSend,
    required this.onStop,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool running, forceWeb, canClear;
  final VoidCallback onToggleWeb, onStop, onClear;
  final void Function([String?]) onSend;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(
              tooltip: canClear ? 'Bersihkan chat' : null,
              onPressed: canClear ? onClear : null,
              icon: const Icon(Icons.delete_sweep_outlined),
              color: C.slate500,
            ),
            IconButton(
              tooltip: forceWeb ? 'Selalu cari di web: aktif' : 'Selalu cari di web: otomatis',
              onPressed: onToggleWeb,
              icon: Icon(forceWeb ? Icons.travel_explore_rounded : Icons.public_off_rounded),
              color: forceWeb ? C.sky : C.slate400,
            ),
            Expanded(
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: const InputDecoration(hintText: 'Tanya soal materi kuliah…'),
              ),
            ),
            const SizedBox(width: 6),
            running
                ? IconButton.filled(
                    onPressed: onStop,
                    style: IconButton.styleFrom(backgroundColor: C.red),
                    icon: const Icon(Icons.stop_rounded),
                  )
                : IconButton.filled(
                    onPressed: () => onSend(),
                    style: IconButton.styleFrom(backgroundColor: C.navy),
                    icon: const Icon(Icons.send_rounded, color: C.amber),
                  ),
          ]),
        ),
      ),
    );
  }
}
