// Tab 4 — Model: RWKV-V7 self-hosted on the phone. Download or import GGUF
// models, see the constant-size RNN state (slide 04.1), tune generation.
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/app_state.dart';
import '../services/model_catalog.dart';
import 'theme.dart';
import 'widgets.dart';

class ModelPage extends StatefulWidget {
  const ModelPage({super.key});
  @override
  State<ModelPage> createState() => _ModelPageState();
}

class _ModelPageState extends State<ModelPage> {
  double? _importProgress;

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _import(AppState app) async {
    final f = await FilePicker.pickFile();
    if (f == null) return;
    if (!f.name.toLowerCase().endsWith('.gguf')) {
      _toast('Pilih file model berformat .gguf (RWKV-V7).');
      return;
    }
    setState(() => _importProgress = 0);
    try {
      final size = await f.xFile.length();
      final name = await app.importModel(f.name, f.xFile.openRead(), size, (p) {
        if (mounted) setState(() => _importProgress = p);
      });
      setState(() => _importProgress = null);
      if (name == embeddingModel.file) {
        // the e5 GGUF goes to the embedder, not to the chat model slot
        await app.loadEmbedder();
        _toast('Model embedding ${embeddingModel.title} siap.');
        return;
      }
      await app.loadLlm(name);
      if (app.llmStatus == EngineStatus.error) _toast('Gagal memuat: ${app.llmError}');
    } catch (e) {
      setState(() => _importProgress = null);
      _toast('Gagal mengimpor: $e');
    }
  }

  Future<void> _confirmDelete(AppState app, String file) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus file model?'),
        content: Text('$file akan dihapus dari HP ini. Kamu bisa mengunduhnya lagi nanti.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok == true) await app.deleteModelFile(file);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final installed = app.installedModels();
    final catalogFiles = rwkvModels.map((m) => m.file).toSet();
    final others = installed.where((f) => !catalogFiles.contains(app.nameOf(f))).toList();

    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 28), children: [
      _ActiveCard(app: app),
      const SizedBox(height: 18),
      const Kicker('Pilih otak Dosenator (RWKV-V7 · GGUF)'),
      const SizedBox(height: 4),
      Text(
        app.deviceRamBytes > 0
            ? 'RAM HP ini ${formatBytes(app.deviceRamBytes)}. Model diunduh sekali dari Hugging Face, lalu berjalan offline.'
            : 'Model diunduh sekali dari Hugging Face, lalu berjalan offline.',
        style: const TextStyle(fontSize: 12, color: C.slate500),
      ),
      const SizedBox(height: 10),
      for (final m in rwkvModels) ...[
        _CatalogTile(
          m: m,
          app: app,
          onDelete: () => _confirmDelete(app, m.file),
        ),
        const SizedBox(height: 8),
      ],
      for (final f in others) ...[
        _LocalTile(file: f, app: app, onDelete: () => _confirmDelete(app, app.nameOf(f))),
        const SizedBox(height: 8),
      ],
      if (_importProgress != null) ...[
        LinearProgressIndicator(value: _importProgress, color: C.amber, backgroundColor: C.slate200),
        const SizedBox(height: 4),
        Text('Menyalin model… ${((_importProgress ?? 0) * 100).toStringAsFixed(0)}%',
            style: const TextStyle(fontSize: 12, color: C.slate500)),
      ] else
        OutlinedButton.icon(
          onPressed: () => _import(app),
          icon: const Icon(Icons.file_open_rounded, size: 18),
          label: const Text('Impor file .gguf dari penyimpanan'),
        ),
      const SizedBox(height: 18),
      const Kicker('Embedding untuk RAG'),
      const SizedBox(height: 8),
      _EmbedderTile(app: app),
      const SizedBox(height: 18),
      const Kicker('Pengaturan'),
      const SizedBox(height: 8),
      _SettingsCard(app: app),
    ]);
  }
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final i = app.llmInfo;
    final state = app.rwkvStateBytes;
    // What a Transformer of the same width/depth would cache (K and V, fp16)
    final kv = i == null ? 0 : 2 * i.nLayer * app.settings.nCtx * i.nEmbd * 2;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Kicker('Self-hosted · on-device', color: C.amber),
          const Spacer(),
          if (app.llmStatus == EngineStatus.loading)
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber)),
        ]),
        const SizedBox(height: 6),
        Text(
          switch (app.llmStatus) {
            EngineStatus.ready => i!.name.isNotEmpty ? i.name.replaceAll('.pth', '') : i.desc,
            EngineStatus.loading => 'Memuat ${app.llmFile}…',
            EngineStatus.error => 'Model gagal dimuat',
            EngineStatus.none => 'Belum ada model aktif',
          },
          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
        ),
        if (app.llmStatus == EngineStatus.error && app.llmError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(app.llmError!, style: const TextStyle(color: C.red, fontSize: 12)),
          ),
        if (app.llmStatus == EngineStatus.none)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Unduh salah satu model di bawah. Semua inferensi berjalan di CPU HP ini lewat llama.cpp — '
              'tanpa server, tanpa kirim data ke cloud.',
              style: TextStyle(color: C.slate300, fontSize: 12.5, height: 1.5),
            ),
          ),
        if (i != null && app.llmReady) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            Pill('${(i.nParams / 1e6).toStringAsFixed(0)}M parameter', bg: C.slate800, fg: C.slate300),
            Pill('${i.nLayer} layer · d=${i.nEmbd}', bg: C.slate800, fg: C.slate300),
            Pill(formatBytes(i.sizeBytes), bg: C.slate800, fg: C.slate300),
            Pill('tokenizer ${i.nVocab} token', bg: C.slate800, fg: C.slate300),
            Pill('prompt: ${app.style.label}', bg: C.slate800, fg: C.sky300),
          ]),
          const SizedBox(height: 14),
          const Text('Memori saat menjawab (konteks 4.096 token)',
              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          _Bar(label: 'RWKV-V7 · state tetap O(1)', bytes: state, max: kv, color: C.green),
          const SizedBox(height: 6),
          _Bar(label: 'Transformer setara · KV-cache O(n)', bytes: kv, max: kv, color: C.red),
          const SizedBox(height: 8),
          const Text(
            'State RWKV-V7 tidak bertambah walau chat makin panjang, jadi muat di RAM HP. '
            'RAG menjaga konteks tetap pendek supaya model tidak “lupa”.',
            style: TextStyle(color: C.slate400, fontSize: 11.5, height: 1.5),
          ),
          const SizedBox(height: 10),
          Text('CPU: ${i.systemInfo.replaceAll(' | ', '  ').replaceAll('CPU : ', '').trim()}',
              style: const TextStyle(color: C.slate500, fontSize: 10.5, fontFamily: 'monospace')),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: app.busy > 0 ? null : app.unloadLlm,
              icon: const Icon(Icons.eject_rounded, size: 16, color: C.slate400),
              label: const Text('Lepas dari memori', style: TextStyle(color: C.slate400)),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.bytes, required this.max, required this.color});
  final String label;
  final int bytes, max;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(color: C.slate300, fontSize: 11.5))),
          Text(formatBytes(bytes), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: max == 0 ? 0 : (bytes / max).clamp(0.015, 1.0),
            minHeight: 7,
            backgroundColor: C.slate800,
            color: color,
          ),
        ),
      ]);
}

class _CatalogTile extends StatelessWidget {
  const _CatalogTile({required this.m, required this.app, required this.onDelete});
  final CatalogModel m;
  final AppState app;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final have = app.fileOf(m).existsSync();
    final active = app.llmFile == m.file && app.llmReady;
    final dl = app.downloads[m.id];
    final lowRam = app.deviceRamBytes > 0 && app.deviceRamBytes < m.minRamGb * 0.9e9;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: active ? C.green600 : C.slate200, width: active ? 1.6 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(m.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: C.navy)),
            ),
            Pill(m.badge,
                bg: m.badge == 'Disarankan' ? C.amber100 : C.slate100, fg: m.badge == 'Disarankan' ? C.amber700 : C.slate600),
          ]),
          const SizedBox(height: 4),
          Text(m.note, style: const TextStyle(fontSize: 12.5, color: C.slate500, height: 1.4)),
          const SizedBox(height: 6),
          Text('${m.sizeLabel} · RAM ≥ ${m.minRamGb} GB · ${m.file}',
              style: TextStyle(fontSize: 11, color: lowRam ? C.red : C.slate400)),
          if (app.downloadErrors[m.id] != null && dl == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(app.downloadErrors[m.id]!, style: const TextStyle(fontSize: 12, color: C.red)),
            ),
          if (dl != null) ...[
            const SizedBox(height: 8),
            _DownloadBar(app: app, dl: dl),
          ] else ...[
            const SizedBox(height: 8),
            Row(children: [
              if (!have)
                FilledButton.icon(
                  onPressed: () => app.download(m),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(app.partialBytes(m) > 0 ? 'Lanjutkan (${formatBytes(app.partialBytes(m))})' : 'Unduh'),
                )
              else if (active)
                const Pill('Aktif', bg: C.green100, fg: C.green600, icon: Icons.check_circle)
              else
                FilledButton.icon(
                  onPressed: app.llmStatus == EngineStatus.loading || app.busy > 0 ? null : () => app.loadLlm(m.file),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Pakai'),
                ),
              const Spacer(),
              if (have)
                IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline_rounded), color: C.slate400),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _LocalTile extends StatelessWidget {
  const _LocalTile({required this.file, required this.app, required this.onDelete});
  final File file;
  final AppState app;
  final VoidCallback onDelete;
  @override
  Widget build(BuildContext context) {
    final name = app.nameOf(file);
    final active = app.llmFile == name && app.llmReady;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.description_outlined, color: C.violet),
        title: Text(name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        subtitle: Text('Diimpor · ${formatBytes(file.lengthSync())}', style: const TextStyle(fontSize: 12)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (active)
            const Pill('Aktif', bg: C.green100, fg: C.green600)
          else
            TextButton(onPressed: app.busy > 0 ? null : () => app.loadLlm(name), child: const Text('Pakai')),
          IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline_rounded), color: C.slate400),
        ]),
      ),
    );
  }
}

class _EmbedderTile extends StatelessWidget {
  const _EmbedderTile({required this.app});
  final AppState app;
  @override
  Widget build(BuildContext context) {
    final m = embeddingModel;
    final have = app.fileOf(m).existsSync();
    final dl = app.downloads[m.id];
    final kbp = app.kb.progress;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.hub_rounded, color: C.sky),
            const SizedBox(width: 8),
            Expanded(child: Text(m.title, style: const TextStyle(fontWeight: FontWeight.w800, color: C.navy))),
            switch (app.embStatus) {
              EngineStatus.ready => const Pill('Aktif', bg: C.green100, fg: C.green600),
              EngineStatus.loading => const Pill('Memuat…'),
              EngineStatus.error => const Pill('Gagal', bg: C.red100, fg: C.red),
              EngineStatus.none => Pill(dl != null ? 'Mengunduh…' : have ? 'Belum dimuat' : 'Belum diunduh',
                  bg: C.slate100, fg: C.slate600),
            },
          ]),
          const SizedBox(height: 6),
          Text('${m.note} ${m.sizeLabel}.', style: const TextStyle(fontSize: 12.5, color: C.slate500, height: 1.4)),
          Text('Tanpa model ini pencarian tetap jalan dengan BM25 (kata kunci).',
              style: const TextStyle(fontSize: 12, color: C.slate400)),
          if (app.embError != null)
            Text(app.embError!, style: const TextStyle(fontSize: 12, color: C.red)),
          if (app.downloadErrors[m.id] != null && dl == null)
            Text(app.downloadErrors[m.id]!, style: const TextStyle(fontSize: 12, color: C.red)),
          if (kbp != null) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: kbp.$2 == 0 ? null : kbp.$1 / kbp.$2, color: C.sky, backgroundColor: C.slate100),
            Text(kbp.$3, style: const TextStyle(fontSize: 11.5, color: C.slate500)),
          ],
          const SizedBox(height: 8),
          if (dl != null)
            _DownloadBar(app: app, dl: dl)
          else if (!have)
            FilledButton.icon(
              onPressed: () => app.download(m),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(app.partialBytes(m) > 0
                  ? 'Lanjutkan (${formatBytes(app.partialBytes(m))} / ${m.sizeLabel})'
                  : 'Unduh (${m.sizeLabel})'),
            )
          else if (app.embStatus != EngineStatus.ready)
            FilledButton(onPressed: app.loadEmbedder, child: const Text('Muat embedding')),
        ]),
      ),
    );
  }
}

class _SettingsCard extends StatefulWidget {
  const _SettingsCard({required this.app});
  final AppState app;
  @override
  State<_SettingsCard> createState() => _SettingsCardState();
}

class _SettingsCardState extends State<_SettingsCard> {
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final s = app.settings;
    Widget slider(String label, String value, double v, double min, double max, int div, void Function(double) on,
        {String? hint}) =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.navy))),
            Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: C.sky)),
          ]),
          if (hint != null) Text(hint, style: const TextStyle(fontSize: 11.5, color: C.slate400)),
          Slider(value: v.clamp(min, max), min: min, max: max, divisions: div, onChanged: (x) => setState(() => on(x)),
              onChangeEnd: (_) => app.applySettings()),
        ]);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: s.webAgent,
            activeThumbColor: C.sky,
            title: const Text('AI Agent pencari info web', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            subtitle: const Text('Kalau materi kurang cocok, cari di Wikipedia. Hanya kata kunci pertanyaan yang dikirim.',
                style: TextStyle(fontSize: 12)),
            onChanged: (v) {
              setState(() => s.webAgent = v);
              app.applySettings();
            },
          ),
          const Divider(),
          const SizedBox(height: 8),
          slider('Thread CPU', '${s.threads}', s.threads.toDouble(), 1, 8, 7, (x) => s.threads = x.round(),
              hint: 'Berlaku setelah model dimuat ulang. Lebih banyak belum tentu lebih cepat: 4 biasanya paling pas.'),
          slider('Potongan konteks (top-k)', '${s.topK}', s.topK.toDouble(), 1, 6, 5, (x) => s.topK = x.round()),
          slider('Kata per potongan di prompt', '${s.ctxWords}', s.ctxWords.toDouble(), 40, 220, 9,
              (x) => s.ctxWords = x.round(),
              hint: 'Lebih pendek = lebih cepat di HP; lebih panjang = konteks lebih lengkap.'),
          slider('Panjang jawaban maks', '${s.maxTokens} token', s.maxTokens.toDouble(), 64, 1024, 30,
              (x) => s.maxTokens = x.round()),
          slider('Temperature', s.temperature.toStringAsFixed(2), s.temperature, 0, 1.5, 30, (x) => s.temperature = x),
          slider('Top-p', s.topP.toStringAsFixed(2), s.topP, 0.05, 1, 19, (x) => s.topP = x),
          Row(children: [
            const Expanded(
              child: Text('Format prompt', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.navy)),
            ),
            DropdownButton<String>(
              value: s.styleOverride,
              underline: const SizedBox.shrink(),
              style: const TextStyle(fontSize: 13, color: C.navy, fontFamily: 'PlusJakartaSans'),
              items: const [
                DropdownMenuItem(value: 'auto', child: Text('Otomatis')),
                DropdownMenuItem(value: 'classic', child: Text('User/Assistant')),
                DropdownMenuItem(value: 'nas', child: Text('NAS ✿ (G1n)')),
              ],
              onChanged: (v) {
                setState(() => s.styleOverride = v ?? 'auto');
                app.applySettings();
              },
            ),
          ]),
          const SizedBox(height: 6),
          if (app.llmFile != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: app.busy > 0 ? null : () => app.applySettings(reload: true),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Muat ulang model dengan pengaturan ini'),
              ),
            ),
        ]),
      ),
    );
  }
}

class _DownloadBar extends StatelessWidget {
  const _DownloadBar({required this.app, required this.dl});
  final AppState app;
  final ActiveDownload dl;
  @override
  Widget build(BuildContext context) {
    final p = dl.progress;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LinearProgressIndicator(value: p?.fraction, color: C.amber, backgroundColor: C.slate100),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: Text(
            p == null
                ? 'Menghubungi Hugging Face…'
                : '${formatBytes(p.received)} / ${formatBytes(p.total)} · ${formatBytes(p.bytesPerSec)}/s',
            style: const TextStyle(fontSize: 11.5, color: C.slate500),
          ),
        ),
        TextButton(onPressed: () => app.cancelDownload(dl.model.id), child: const Text('Batal')),
      ]),
    ]);
  }
}
