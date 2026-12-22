// Global state: settings, the two on-device engines (RWKV-V7 chat model and
// e5 embedding model), model files and the knowledge base.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../engine/native_engine.dart';
import '../engine/prompt_format.dart';
import 'downloader.dart';
import 'knowledge_base.dart';
import 'model_catalog.dart';
import 'settings.dart';
import 'web_agent.dart';

enum EngineStatus { none, loading, ready, error }

class ActiveDownload {
  ActiveDownload(this.model, this.downloader);
  final CatalogModel model;
  final Downloader downloader;
  DownloadProgress? progress;
}

class AppState extends ChangeNotifier {
  final Settings settings = Settings();
  final NativeEngine llm = NativeEngine();
  final NativeEngine embedder = NativeEngine();
  final WebAgent web = WebAgent();
  late KnowledgeBase kb;
  late Directory modelsDir;

  bool initialized = false;
  String? initError;

  EngineStatus llmStatus = EngineStatus.none;
  String? llmError;
  String? llmFile;
  PromptStyle style = PromptStyle.classic;

  EngineStatus embStatus = EngineStatus.none;
  String? embError;

  final Map<String, ActiveDownload> downloads = {};
  final Map<String, String> downloadErrors = {};
  int deviceRamBytes = 0;
  int busy = 0; // generations in progress

  ModelInfo? get llmInfo => llm.info;
  bool get llmReady => llmStatus == EngineStatus.ready;
  bool get embReady => embStatus == EngineStatus.ready;

  Future<void> init() async {
    try {
      await settings.load();
      final support = await getApplicationSupportDirectory();
      modelsDir = Directory('${support.path}/models');
      await modelsDir.create(recursive: true);
      // copies cut short when the app was closed mid-import
      await for (final f in modelsDir.list()) {
        if (f is File && f.path.endsWith('.import')) await f.delete();
      }
      kb = KnowledgeBase(Directory('${support.path}/kb'));
      kb.addListener(notifyListeners);
      await kb.load();
      deviceRamBytes = await _readRam();
      initialized = true;
      notifyListeners();
      // Load what is already on the phone (mmap: takes about a second).
      unawaited(_autoLoad());
    } catch (e) {
      initError = e.toString();
      initialized = true;
      notifyListeners();
    }
  }

  Future<void> _autoLoad() async {
    if (fileOf(embeddingModel).existsSync()) await loadEmbedder();
    final f = settings.modelFile;
    if (f != null && File('${modelsDir.path}/$f').existsSync()) {
      await loadLlm(f);
    }
  }

  static Future<int> _readRam() async {
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        final s = await File('/proc/meminfo').readAsString();
        final m = RegExp(r'MemTotal:\s+(\d+)\s+kB').firstMatch(s);
        if (m != null) return int.parse(m.group(1)!) * 1024;
      }
    } catch (_) {}
    return 0;
  }

  File fileOf(CatalogModel m) => File('${modelsDir.path}/${m.file}');

  /// GGUF files present in the models directory (chat models only).
  List<File> installedModels() {
    if (!initialized) return const [];
    return modelsDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.gguf') && !f.path.endsWith(embeddingModel.file))
        .toList()
      ..sort((a, b) => a.lengthSync().compareTo(b.lengthSync()));
  }

  String nameOf(File f) => f.uri.pathSegments.last;

  Future<void> loadLlm(String fileName) async {
    llmStatus = EngineStatus.loading;
    llmError = null;
    llmFile = fileName;
    notifyListeners();
    try {
      await llm.load('${modelsDir.path}/$fileName', nCtx: settings.nCtx, threads: settings.threads);
      style = settings.styleFor(fileName);
      llmStatus = EngineStatus.ready;
      settings.modelFile = fileName;
      await settings.save();
    } catch (e) {
      llmStatus = EngineStatus.error;
      llmError = e.toString();
      llmFile = null;
    }
    notifyListeners();
  }

  Future<void> unloadLlm() async {
    await llm.unload();
    llmStatus = EngineStatus.none;
    llmFile = null;
    notifyListeners();
  }

  /// Re-applies prompt style / threads after a settings change.
  Future<void> applySettings({bool reload = false}) async {
    await settings.save();
    if (llmFile != null) {
      style = settings.styleFor(llmFile!);
      if (reload) await loadLlm(llmFile!);
    }
    notifyListeners();
  }

  Future<void> loadEmbedder() async {
    embStatus = EngineStatus.loading;
    embError = null;
    notifyListeners();
    try {
      await embedder.load(fileOf(embeddingModel).path, embedding: true, threads: settings.threads);
      embStatus = EngineStatus.ready;
      notifyListeners();
      if (kb.chunks.any((c) => c.vec == null) || kb.embedderId != embeddingModel.id) {
        await kb.embedMissing(embedder, embeddingModel.id);
      }
    } catch (e) {
      embStatus = EngineStatus.error;
      embError = e.toString();
    }
    notifyListeners();
  }

  Future<void> deleteModelFile(String fileName) async {
    if (llmFile == fileName) await unloadLlm();
    if (fileName == embeddingModel.file) {
      await embedder.unload();
      embStatus = EngineStatus.none;
    }
    final f = File('${modelsDir.path}/$fileName');
    if (await f.exists()) await f.delete();
    if (settings.modelFile == fileName) {
      settings.modelFile = null;
      await settings.save();
    }
    notifyListeners();
  }

  Future<void> download(CatalogModel m) async {
    if (downloads.containsKey(m.id)) return;
    final d = ActiveDownload(m, Downloader());
    downloads[m.id] = d;
    downloadErrors.remove(m.id);
    notifyListeners();
    try {
      await d.downloader.download(m.url, fileOf(m), expectedSize: m.sizeBytes, onProgress: (p) {
        d.progress = p;
        notifyListeners();
      });
      downloads.remove(m.id);
      notifyListeners();
      if (m.embedding) {
        await loadEmbedder();
      } else if (!llmReady) {
        await loadLlm(m.file);
      }
    } catch (e) {
      downloads.remove(m.id);
      if (e is! DownloadCancelled) {
        downloadErrors[m.id] = 'Unduhan gagal: ${downloadErrorText(e, partBytes: partialBytes(m))}';
      }
      notifyListeners();
    }
  }

  void cancelDownload(String id) => downloads[id]?.downloader.cancel();

  /// Bytes already saved by an interrupted download of [m] (0 if none).
  int partialBytes(CatalogModel m) {
    final f = File('${fileOf(m).path}.part');
    return f.existsSync() ? f.lengthSync() : 0;
  }

  /// Copies a GGUF picked by the user into app storage (content URIs on
  /// Android cannot be memory-mapped directly).
  Future<String> importModel(String name, Stream<List<int>> data, int size, void Function(double) onProgress) async {
    final safe = name.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final dest = File('${modelsDir.path}/$safe');
    // not ".part": that suffix marks an interrupted download, and the model
    // tile would offer "Lanjutkan" on a file that is still being copied
    final tmp = File('${dest.path}.import');
    final sink = tmp.openWrite();
    var n = 0;
    try {
      await for (final c in data) {
        sink.add(c);
        n += c.length;
        if (size > 0) onProgress(n / size);
      }
      await sink.close();
    } catch (_) {
      await sink.close().catchError((_) {});
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    if (safe == embeddingModel.file) await embedder.unload();
    if (llmFile == safe) await unloadLlm();
    if (await dest.exists()) await dest.delete();
    await tmp.rename(dest.path);
    return safe;
  }

  /// Recurrent state of RWKV-V7 per layer: wkv matrix (n_embd x 64 floats)
  /// plus two token-shift vectors. Constant, whatever the context length.
  int get rwkvStateBytes {
    final i = llm.info;
    if (i == null || !i.recurrent) return 0;
    return i.nLayer * (i.nEmbd * 64 + 2 * i.nEmbd) * 4;
  }
}
