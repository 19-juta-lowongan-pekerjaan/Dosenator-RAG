import 'package:flutter/material.dart';

import '../rag/retriever.dart';
import '../services/assistant.dart';
import '../services/web_agent.dart';
import 'theme.dart';

/// Small uppercase label used across the deck ("BUKTI DARI DATA KELAS").
class Kicker extends StatelessWidget {
  const Kicker(this.text, {super.key, this.color = C.slate500});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: color));
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.bg = C.amber100, this.fg = C.amber700, this.icon});
  final String text;
  final Color bg, fg;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 5)],
          Flexible(
            child: Text(text,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg), overflow: TextOverflow.ellipsis),
          ),
        ]),
      );
}

/// Light rendering of the markdown the model writes (bold, headings, lists).
class MdText extends StatelessWidget {
  const MdText(this.text, {super.key, this.color = Colors.white, this.size = 14, this.cursor = false});
  final String text;
  final Color color;
  final double size;
  final bool cursor;

  @override
  Widget build(BuildContext context) {
    var text = this.text;
    // while streaming, "**" whose closing pair has not arrived yet would show
    // as two raw asterisks: hide it until the bold span is complete
    if (cursor && '**'.allMatches(text).length.isOdd) {
      final i = text.lastIndexOf('**');
      text = text.substring(0, i) + text.substring(i + 2);
    }
    final lines = text.split('\n');
    final children = <Widget>[];
    for (var i = 0; i < lines.length; i++) {
      var l = lines[i].trimRight();
      final last = i == lines.length - 1;
      if (l.trim().isEmpty) {
        if (children.isNotEmpty) children.add(const SizedBox(height: 6));
        continue;
      }
      if (RegExp(r'^\s*(---+|\*\*\*+)\s*$').hasMatch(l)) continue;
      final h = RegExp(r'^\s*#{1,6}\s+(.*)$').firstMatch(l);
      final bullet = RegExp(r'^(\s*)([-*•]|\d{1,2}[.)])\s+(.*)$').firstMatch(l);
      if (h != null) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: _rich(h.group(1)!, size + 1, FontWeight.w800, last),
        ));
      } else if (bullet != null) {
        final indent = bullet.group(1)!.length.clamp(0, 8) * 4.0;
        final mark = RegExp(r'\d').hasMatch(bullet.group(2)!) ? bullet.group(2)! : '•';
        children.add(Padding(
          padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 18,
                child: Text(mark, style: TextStyle(color: color.withValues(alpha: .8), fontSize: size, height: 1.5))),
            Expanded(child: _rich(bullet.group(3)!, size, FontWeight.w400, last)),
          ]),
        ));
      } else {
        children.add(_rich(l, size, FontWeight.w400, last));
      }
    }
    if (children.isEmpty && cursor) children.add(_rich('', size, FontWeight.w400, true));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  Widget _rich(String s, double size, FontWeight w, bool last) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|\*(\S.*?\S|\S)\*|`([^`]+)`|\[(W?\d{1,2})\]');
    var pos = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > pos) spans.add(TextSpan(text: s.substring(pos, m.start)));
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w800)));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(text: m.group(2), style: const TextStyle(fontStyle: FontStyle.italic)));
      } else if (m.group(3) != null) {
        spans.add(TextSpan(text: m.group(3), style: const TextStyle(fontFamily: 'monospace')));
      } else {
        spans.add(TextSpan(
            text: '[${m.group(4)}]', style: const TextStyle(color: C.sky300, fontWeight: FontWeight.w700)));
      }
      pos = m.end;
    }
    if (pos < s.length) spans.add(TextSpan(text: s.substring(pos)));
    if (cursor && last) {
      spans.add(const TextSpan(text: ' ▍', style: TextStyle(color: C.green)));
    }
    return Text.rich(TextSpan(children: spans),
        style: TextStyle(color: color, fontSize: size, height: 1.5, fontWeight: w));
  }
}

/// Citation chip ("Modul 2 · hlm. 3–5"); tap to read the retrieved passage.
class SourceChip extends StatelessWidget {
  const SourceChip({super.key, required this.label, required this.onTap, this.icon = Icons.menu_book_rounded, this.dark = true});
  final String label;
  final VoidCallback onTap;
  final IconData icon;
  final bool dark;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: dark ? C.slate700 : C.slate300),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: dark ? C.sky300 : C.sky),
            const SizedBox(width: 5),
            Flexible(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: dark ? C.sky300 : C.sky)),
            ),
          ]),
        ),
      );
}

void showHit(BuildContext context, Hit h, int n) => _sheet(
      context,
      '[$n] ${h.chunk.source}',
      h.chunk.text,
      [
        'Skor gabungan ${(h.score * 100).toStringAsFixed(0)}%',
        if (h.cosine != null) 'Cosine e5 ${h.cosine!.toStringAsFixed(3)}',
        'BM25 ${(h.bm25 * 100).toStringAsFixed(0)}%',
        'Kata kunci cocok ${(h.coverage * 100).toStringAsFixed(0)}%',
      ],
    );

void showWeb(BuildContext context, WebSnippet w, int n) =>
    _sheet(context, '[W$n] Wikipedia · ${w.title}', w.text, ['Sumber: ${w.url}', 'Dicari oleh AI Agent']);

void _sheet(BuildContext context, String title, String body, List<String> meta) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      maxChildSize: .92,
      builder: (_, ctrl) => ListView(controller: ctrl, padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
        const Kicker('Bukti konteks', color: C.sky),
        const SizedBox(height: 6),
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: C.navy)),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in meta) Pill(m, bg: C.slate100, fg: C.slate600),
        ]),
        const SizedBox(height: 14),
        SelectableText(body, style: const TextStyle(fontSize: 14, height: 1.6, color: C.slate700)),
      ]),
    ),
  );
}

/// What the pipeline is doing right now.
class PhaseLine extends StatelessWidget {
  const PhaseLine(this.s, {super.key});
  final AnswerSession s;
  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (s.phase) {
      Phase.retrieving => (Icons.manage_search_rounded, 'Mencari konteks di materi & chat (top-k)…'),
      Phase.web => (Icons.travel_explore_rounded, 'AI Agent mencari info di web…'),
      Phase.prefill => (Icons.memory_rounded, 'RWKV-V7 membaca konteks (${s.promptTokens > 0 ? '${s.promptTokens} token' : 'prefill'})…'),
      Phase.generating => (Icons.bolt_rounded, 'Menulis jawaban token demi token…'),
      _ => (Icons.check, ''),
    };
    if (!s.running) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: C.green)),
        const SizedBox(width: 8),
        Icon(icon, size: 14, color: C.slate400),
        const SizedBox(width: 5),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 11.5, color: C.slate400))),
      ]),
    );
  }
}

String statsLine(AnswerSession s, String? model) {
  final st = s.stats;
  final secs = (s.clock.elapsedMilliseconds / 1000).toStringAsFixed(1);
  if (st == null) return s.usedModel ? '$secs dtk' : 'tanpa model · $secs dtk';
  return '${model ?? 'RWKV-V7'} · prompt ${st.promptTokens} tok (${st.prefillTps.toStringAsFixed(0)} t/s) · '
      '${st.genTokens} tok @ ${st.genTps.toStringAsFixed(1)} t/s · $secs dtk';
}

/// Navy answer bubble with the green "DOSENATOR" label (slide 05).
class DosenatorBubble extends StatelessWidget {
  const DosenatorBubble({super.key, required this.child, this.footer});
  final Widget child;
  final Widget? footer;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
        decoration: const BoxDecoration(
          color: C.navy,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomRight: Radius.circular(16),
            bottomLeft: Radius.circular(3),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('DOSENATOR',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: C.green)),
          const SizedBox(height: 4),
          child,
          if (footer != null) ...[const SizedBox(height: 8), footer!],
        ]),
      );
}

/// Sky question bubble (slide 05).
class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.label, required this.text});
  final String label;
  final String text;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .82),
          child: Container(
            padding: const EdgeInsets.fromLTRB(13, 9, 13, 10),
            decoration: const BoxDecoration(
              color: C.sky,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(3),
              ),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label.toUpperCase(),
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .7, color: C.sky200)),
              const SizedBox(height: 2),
              SelectableText(text, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.45)),
            ]),
          ),
        ),
      );
}

class SourcesRow extends StatelessWidget {
  const SourcesRow(this.s, {super.key});
  final AnswerSession s;
  @override
  Widget build(BuildContext context) {
    if (s.hits.isEmpty && s.web.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (var i = 0; i < s.hits.length; i++)
        SourceChip(
          label: '[${i + 1}] ${s.hits[i].chunk.source}',
          icon: s.hits[i].chunk.kind.name == 'chat' ? Icons.forum_rounded : Icons.menu_book_rounded,
          onTap: () => showHit(context, s.hits[i], i + 1),
        ),
      for (var i = 0; i < s.web.length; i++)
        SourceChip(
          label: '[W${i + 1}] Wikipedia · ${s.web[i].title}',
          icon: Icons.public_rounded,
          onTap: () => showWeb(context, s.web[i], i + 1),
        ),
    ]);
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.title, required this.text, this.action});
  final IconData icon;
  final String title, text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: C.amber100, borderRadius: BorderRadius.circular(16)),
            child: Icon(icon, color: C.amber700, size: 28),
          ),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: C.navy)),
          const SizedBox(height: 6),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: C.slate500, fontSize: 13.5, height: 1.5)),
          if (action != null) ...[const SizedBox(height: 14), action!],
        ]),
      );
}
