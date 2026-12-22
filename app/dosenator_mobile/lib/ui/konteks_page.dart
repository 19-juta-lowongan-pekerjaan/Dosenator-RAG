// Tab 3 — Konteks: upload materials and chat history (indexing pipeline A of
// slide 03.4: upload -> extract -> clean -> chunk -> embed -> vector store).
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../nlp/text_utils.dart';
import '../nlp/wa_parser.dart';
import '../rag/chunk.dart';
import '../services/app_state.dart';
import '../services/importers.dart';
import '../services/model_catalog.dart';
import 'theme.dart';
import 'widgets.dart';

const _steps = ['Upload', 'Ekstraksi', 'Cleaning', 'Chunking', 'Embedding', 'Vector Store'];

class KonteksPage extends StatefulWidget {
  const KonteksPage({super.key});
  @override
  State<KonteksPage> createState() => _KonteksPageState();
}

class _KonteksPageState extends State<KonteksPage> {
  int? _step; // index in _steps while importing
  String _detail = '';

  bool get _busy => _step != null;

  void _setStep(int? s, [String detail = '']) {
    if (!mounted) return;
    setState(() {
      _step = s;
      _detail = detail;
    });
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  String _newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  Future<(String, Uint8List)?> _pick(List<String> ext) async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ext);
    if (f == null) return null;
    _setStep(0, f.name);
    return (f.name, await f.xFile.readAsBytes());
  }

  Future<void> _finish(AppState app, KDoc doc, List<KChunk> chunks) async {
    if (chunks.isEmpty) {
      _setStep(null);
      _toast('Tidak ada teks yang bisa diindeks.');
      return;
    }
    _setStep(app.embReady ? 4 : 5, '${chunks.length} potongan');
    await app.kb.addDocument(doc, chunks,
        embedder: app.embReady ? app.embedder : null, embedderName: embeddingModel.id);
    _setStep(null);
    _toast('“${doc.title}” masuk ke konteks (${chunks.length} potongan).');
  }

  Future<void> _addPdf() async {
    final app = AppScope.of(context);
    try {
      final picked = await _pick(['pdf']);
      if (picked == null) return;
      final (name, bytes) = picked;
      final title = Importers.prettyTitle(name);
      _setStep(1, 'Membaca halaman…');
      final pdf = await Importers.pdf(bytes, name, onPage: (i, n) => _setStep(1, 'Halaman $i/$n'));
      if (pdf.emptyPages == pdf.pages.length) {
        _setStep(null);
        _toast('PDF ini tidak punya lapisan teks (hasil scan/terproteksi). Salin isinya lewat “Tulis Catatan”.');
        return;
      }
      _setStep(2, 'Merapikan teks');
      _setStep(3, '±300–500 token per potongan');
      final id = _newId();
      final chunks = Chunker.pages(id, title, pdf.pages);
      await _finish(
        app,
        KDoc(id: id, title: title, kind: DocKind.materi, added: DateTime.now(), stats: {
          'hlm': pdf.pages.length,
          'kata': pdf.wordCount,
          'potongan': chunks.length,
          if (pdf.emptyPages > 0) 'hlm_kosong': pdf.emptyPages,
        }),
        chunks,
      );
    } catch (e) {
      _setStep(null);
      _toast('Gagal membaca PDF: $e');
    }
  }

  Future<void> _addChat() async {
    final app = AppScope.of(context);
    try {
      final picked = await _pick(['txt', 'zip']);
      if (picked == null) return;
      final (name, bytes) = picked;
      _setStep(1, 'Parsing format WhatsApp');
      final text = name.toLowerCase().endsWith('.zip') ? Importers.whatsAppTextFromZip(bytes) : Importers.decodeText(bytes);
      if (text == null || text.trim().isEmpty) {
        _setStep(null);
        _toast('Tidak menemukan file .txt di dalam zip.');
        return;
      }
      if (!Importers.looksLikeWhatsApp(text)) {
        // plain text file -> note
        final id = _newId();
        final title = name.replaceAll(RegExp(r'\.(txt|zip)$', caseSensitive: false), '');
        _setStep(3);
        await _finish(app, KDoc(id: id, title: title, kind: DocKind.catatan, added: DateTime.now(), stats: {'kata': text.split(RegExp(r'\s+')).length}),
            Chunker.pages(id, title, [text], kind: DocKind.catatan));
        return;
      }
      final first = Importers.parseWhatsApp(text);
      if (!mounted) return;
      final roles = await showDialog<Map<String, String>>(
        context: context,
        builder: (_) => _RolesDialog(senders: first.senders),
      );
      if (roles == null) {
        _setStep(null);
        return;
      }
      _setStep(2, 'Filter, anonimisasi & normalisasi');
      final r = Importers.parseWhatsApp(text, roles: roles);
      _setStep(3, 'Kelompokkan per tanggal');
      final id = _newId();
      final chunks = Chunker.chat(id, r);
      final weeks = r.first == null ? 0 : (r.last!.difference(r.first!).inDays / 7).ceil();
      final title = 'Chat grup · ${r.first == null ? '' : '${tanggalId(r.first!)} – ${tanggalId(r.last!)}'}';
      await _finish(
        app,
        KDoc(id: id, title: title, kind: DocKind.chat, added: DateTime.now(), stats: {
          'pesan': r.messages.length,
          'pengirim': r.senders.length,
          'pekan': weeks,
          'sistem_dibuang': r.stats['sistem'] ?? 0,
          'media': r.stats['media'] ?? 0,
          'izin': r.stats['jenis_izin'] ?? 0,
          'tugas': r.stats['jenis_tugas'] ?? 0,
          'potongan': chunks.length,
        }),
        chunks,
      );
    } catch (e) {
      _setStep(null);
      _toast('Gagal memproses chat: $e');
    }
  }

  Future<void> _addNote() async {
    final app = AppScope.of(context);
    // not dismissed by a tap outside: typed notes would be lost
    final res = await showDialog<(String, String)>(
        context: context, barrierDismissible: false, builder: (_) => const _NoteDialog());
    if (res == null) return;
    final (title, text) = res;
    final id = _newId();
    _setStep(3);
    await _finish(app, KDoc(id: id, title: title, kind: DocKind.catatan, added: DateTime.now(), stats: {'kata': text.split(RegExp(r'\s+')).length}),
        Chunker.pages(id, title, [text], kind: DocKind.catatan));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final kb = app.kb;
    final materiPages = kb.docs.where((d) => d.kind == DocKind.materi).fold<int>(0, (s, d) => s + ((d.stats['hlm'] as num?)?.toInt() ?? 0));
    final chatMsgs = kb.docs.where((d) => d.kind == DocKind.chat).fold<int>(0, (s, d) => s + ((d.stats['pesan'] as num?)?.toInt() ?? 0));
    final busy = _busy || kb.progress != null;

    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 28), children: [
      Row(children: [
        _Stat('${kb.docs.length}', 'dokumen', C.sky),
        _Stat('$materiPages', 'hlm materi', C.violet),
        _Stat('$chatMsgs', 'pesan chat', C.green600),
        _Stat('${kb.chunks.length}', 'potongan', C.amber700),
      ]),
      const SizedBox(height: 6),
      Text(
        kb.chunks.isEmpty
            ? 'Belum ada konteks.'
            : app.embReady
                ? '${kb.vectorCount}/${kb.chunks.length} potongan sudah punya embedding e5 (pencarian semantik + BM25).'
                : 'Embedding belum aktif: pencarian memakai BM25. Unduh model embedding di tab Model.',
        style: const TextStyle(fontSize: 12, color: C.slate500),
      ),
      const SizedBox(height: 14),
      _UploadButton(
        icon: Icons.picture_as_pdf_rounded,
        color: C.red,
        title: 'Upload Materi (PDF)',
        text: 'Modul, slide, RPS, atau soal. Teks diambil per halaman untuk rujukan “hlm.”',
        onTap: busy ? null : _addPdf,
      ),
      const SizedBox(height: 10),
      _UploadButton(
        icon: Icons.forum_rounded,
        color: C.green600,
        title: 'Import Chat Grup WhatsApp',
        text: 'Hasil “Ekspor chat” (.txt / .zip). Nama, NIM & nomor HP disamarkan sebelum disimpan.',
        onTap: busy ? null : _addChat,
      ),
      const SizedBox(height: 10),
      _UploadButton(
        icon: Icons.edit_note_rounded,
        color: C.amber700,
        title: 'Tulis Catatan / Pengumuman',
        text: 'Ketik atau tempel konteks manual: catatan kelas, pengumuman, aturan tugas.',
        onTap: busy ? null : _addNote,
      ),
      if (busy) ...[
        const SizedBox(height: 14),
        _Pipeline(step: _step ?? 4, detail: kb.progress?.$3 ?? _detail, progress: kb.progress),
      ],
      const SizedBox(height: 20),
      if (kb.docs.isNotEmpty) ...[
        Row(children: [
          const Expanded(child: Kicker('Dokumen di konteks')),
          TextButton(
            onPressed: busy ? null : () => _confirmClear(app),
            child: const Text('Hapus semua', style: TextStyle(color: C.red)),
          ),
        ]),
        const SizedBox(height: 4),
        for (final d in kb.docs.reversed) ...[
          _DocCard(doc: d, onDelete: busy ? null : () => app.kb.removeDocument(d.id)),
          const SizedBox(height: 8),
        ],
      ] else
        const EmptyHint(
          icon: Icons.folder_open_rounded,
          title: 'Upload materi dulu',
          text: 'Materi baru cukup di-upload tanpa melatih ulang model. Semua diproses dan disimpan di HP ini.',
        ),
    ]);
  }

  Future<void> _confirmClear(AppState app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus semua konteks?'),
        content: const Text('Semua dokumen, potongan dan embedding di HP ini akan dihapus. Tidak bisa dibatalkan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok == true) await app.kb.clear();
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, this.color);
  final String value, label;
  final Color color;
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color, letterSpacing: -.5)),
          Text(label, style: const TextStyle(fontSize: 11.5, color: C.slate500)),
        ]),
      );
}

class _UploadButton extends StatelessWidget {
  const _UploadButton({required this.icon, required this.color, required this.title, required this.text, this.onTap});
  final IconData icon;
  final Color color;
  final String title, text;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: C.navy)),
                  const SizedBox(height: 2),
                  Text(text, style: const TextStyle(fontSize: 12.5, color: C.slate500, height: 1.4)),
                ]),
              ),
              Icon(Icons.add_circle_outline_rounded, color: onTap == null ? C.slate300 : C.sky),
            ]),
          ),
        ),
      );
}

class _Pipeline extends StatelessWidget {
  const _Pipeline({required this.step, required this.detail, this.progress});
  final int step;
  final String detail;
  final (int, int, String)? progress;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Kicker('A · Indexing', color: C.sky400),
          const SizedBox(height: 10),
          Wrap(spacing: 4, runSpacing: 6, children: [
            for (var i = 0; i < _steps.length; i++)
              Pill(
                _steps[i],
                bg: i < step ? C.slate800 : (i == step ? C.amber : C.slate800),
                fg: i < step ? C.green : (i == step ? C.navy : C.slate500),
                icon: i < step ? Icons.check : null,
              ),
          ]),
          const SizedBox(height: 10),
          if (progress != null)
            LinearProgressIndicator(
              value: progress!.$2 == 0 ? null : progress!.$1 / progress!.$2,
              backgroundColor: C.slate700,
              color: C.amber,
            )
          else
            const LinearProgressIndicator(backgroundColor: C.slate700, color: C.amber),
          const SizedBox(height: 8),
          Text(detail, style: const TextStyle(color: C.slate300, fontSize: 12)),
        ]),
      );
}

class _DocCard extends StatelessWidget {
  const _DocCard({required this.doc, this.onDelete});
  final KDoc doc;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (doc.kind) {
      DocKind.materi => (Icons.menu_book_rounded, C.violet),
      DocKind.chat => (Icons.forum_rounded, C.green600),
      DocKind.catatan => (Icons.sticky_note_2_rounded, C.amber700),
    };
    final stats = doc.stats.entries.map((e) => '${e.value} ${e.key.replaceAll('_', ' ')}').join(' · ');
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _showChunks(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
          child: Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(doc.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: C.navy)),
                  ),
                  const SizedBox(width: 6),
                  Pill(doc.kind.label, bg: color.withValues(alpha: .1), fg: color),
                ]),
                const SizedBox(height: 3),
                Text(stats, style: const TextStyle(fontSize: 11.5, color: C.slate500)),
              ]),
            ),
            IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline_rounded), color: C.slate400),
          ]),
        ),
      ),
    );
  }

  void _showChunks(BuildContext context) {
    final chunks = AppScope.of(context).kb.chunks.where((c) => c.docId == doc.id).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        maxChildSize: .95,
        builder: (_, ctrl) => ListView.separated(
          controller: ctrl,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
          itemCount: chunks.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            if (i == 0) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Kicker('Siap di-index', color: C.sky),
                const SizedBox(height: 4),
                Text(doc.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: C.navy)),
                Text('${chunks.length} potongan', style: const TextStyle(color: C.slate500, fontSize: 12)),
              ]);
            }
            final c = chunks[i - 1];
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.slate50, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.slate200)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(c.source, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: C.sky))),
                  if (c.vec != null) const Pill('vektor', bg: C.green100, fg: C.green600),
                  if (c.meta['jenis'] != null) ...[
                    const SizedBox(width: 4),
                    Pill('${c.meta['jenis']}', bg: C.slate100, fg: C.slate600),
                  ],
                ]),
                const SizedBox(height: 6),
                SelectableText(c.text, style: const TextStyle(fontSize: 12.5, height: 1.5, color: C.slate700)),
                const SizedBox(height: 4),
                Text('±${estimateTokens(c.text)} token', style: const TextStyle(fontSize: 11, color: C.slate400)),
              ]),
            );
          },
        ),
      ),
    );
  }
}

/// Lets the user say who the lecturer and class leader are, so messages are
/// labelled [DOSEN] / [KETUA_KELAS] and everybody else [MHS_xx].
class _RolesDialog extends StatefulWidget {
  const _RolesDialog({required this.senders});
  final List<WaSender> senders;
  @override
  State<_RolesDialog> createState() => _RolesDialogState();
}

class _RolesDialogState extends State<_RolesDialog> {
  late final Map<String, String> roles = {
    for (final s in widget.senders)
      s.name: s.role == 'DOSEN' || s.role == 'KETUA_KELAS' ? s.role : 'MHS',
  };

  @override
  Widget build(BuildContext context) {
    final list = widget.senders.take(60).toList();
    return AlertDialog(
      title: const Text('Siapa dosen & ketua kelas?'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
            'Nama asli hanya dipakai di layar ini untuk menentukan peran, lalu diganti label '
            '[DOSEN], [KETUA_KELAS], [MHS_01]… sebelum disimpan.',
            style: TextStyle(fontSize: 12.5, color: C.slate500, height: 1.4),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: list.length,
              itemBuilder: (_, i) {
                final s = list[i];
                return Row(children: [
                  Expanded(
                    child: Text('${s.name}  (${s.count})',
                        overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  ),
                  DropdownButton<String>(
                    value: roles[s.name],
                    underline: const SizedBox.shrink(),
                    style: const TextStyle(fontSize: 12.5, color: C.navy, fontFamily: 'PlusJakartaSans'),
                    items: const [
                      DropdownMenuItem(value: 'MHS', child: Text('Mahasiswa')),
                      DropdownMenuItem(value: 'DOSEN', child: Text('Dosen')),
                      DropdownMenuItem(value: 'KETUA_KELAS', child: Text('Ketua kelas')),
                    ],
                    onChanged: (v) => setState(() => roles[s.name] = v ?? 'MHS'),
                  ),
                ]);
              },
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: () => Navigator.pop(context, {
            for (final e in roles.entries)
              if (e.value != 'MHS') e.key: e.value,
            // explicit "no lecturer here" so name hints don't override the user
            if (!roles.values.contains('DOSEN')) '\u0000none': 'DOSEN',
            if (!roles.values.contains('KETUA_KELAS')) '\u0000none2': 'KETUA_KELAS',
          }),
          child: const Text('Proses'),
        ),
      ],
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();
  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _title = TextEditingController();
  final _text = TextEditingController();
  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Catatan / pengumuman'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: _title, decoration: const InputDecoration(hintText: 'Judul, mis. Aturan Tugas Akhir')),
            const SizedBox(height: 10),
            TextField(controller: _text, minLines: 6, maxLines: 12, decoration: const InputDecoration(hintText: 'Isi catatan…')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
            onPressed: () {
              final t = _text.text.trim();
              if (t.isEmpty) return;
              Navigator.pop(context, (_title.text.trim().isEmpty ? 'Catatan' : _title.text.trim(), t));
            },
            child: const Text('Simpan'),
          ),
        ],
      );
}
