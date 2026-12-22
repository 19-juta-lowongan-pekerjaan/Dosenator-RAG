// The local vector store (slide 03.4 "Vector Store"): documents, chunks,
// their e5 embeddings and metadata, saved as JSON in app storage.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../engine/native_engine.dart';
import '../nlp/text_utils.dart';
import '../rag/chunk.dart';
import '../rag/retriever.dart';

class KnowledgeBase extends ChangeNotifier {
  KnowledgeBase(this.dir);

  final Directory dir;
  final List<KDoc> docs = [];
  final List<KChunk> chunks = [];

  /// The course vocabulary: most frequent content words of the uploaded
  /// material. The web agent uses it to prefer the academic sense of a term.
  Set<String> topTerms({int n = 40}) {
    final df = <String, int>{};
    for (final c in chunks.where((c) => c.kind != DocKind.chat)) {
      for (final t in (c.terms ?? indexTerms(c.text)).toSet()) {
        if (t.length >= 4) df[t] = (df[t] ?? 0) + 1;
      }
    }
    final top = df.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return top.take(n).map((e) => e.key).toSet();
  }
  String? embedderId; // which embedding model produced the vectors
  Retriever? _retriever;

  /// Indexing progress (null when idle): (done, total, label).
  (int, int, String)? progress;

  File get _file => File('${dir.path}/kb.json');

  int get vectorCount => chunks.where((c) => c.vec != null).length;
  bool get isEmpty => chunks.isEmpty;

  Future<void> load() async {
    if (!await _file.exists()) return;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      docs
        ..clear()
        ..addAll((j['docs'] as List).map((e) => KDoc.fromJson(e as Map<String, dynamic>)));
      chunks
        ..clear()
        ..addAll((j['chunks'] as List).map((e) => KChunk.fromJson(e as Map<String, dynamic>)));
      embedderId = j['embedder'] as String?;
    } catch (e) {
      debugPrint('kb load failed: $e');
    }
    _retriever = null;
    notifyListeners();
  }

  Future<void> _save() async {
    await dir.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'version': 1,
      'embedder': embedderId,
      'docs': docs.map((d) => d.toJson()).toList(),
      'chunks': chunks.map((c) => c.toJson()).toList(),
    }));
    if (await _file.exists()) await _file.delete();
    await tmp.rename(_file.path);
  }

  Retriever get retriever => _retriever ??= Retriever(chunks);

  static String passageText(KChunk c) {
    final words = c.text.split(RegExp(r'\s+'));
    final body = words.length > 380 ? words.take(380).join(' ') : c.text;
    return 'passage: ${c.source}. $body';
  }

  Future<void> addDocument(KDoc doc, List<KChunk> newChunks, {NativeEngine? embedder, String? embedderName}) async {
    docs.add(doc);
    chunks.addAll(newChunks);
    _retriever = null;
    notifyListeners();
    if (embedder != null && embedder.isLoaded) {
      await embedMissing(embedder, embedderName ?? 'e5');
    } else {
      await _save();
    }
    notifyListeners();
  }

  Future<void> removeDocument(String id) async {
    docs.removeWhere((d) => d.id == id);
    chunks.removeWhere((c) => c.docId == id);
    _retriever = null;
    await _save();
    notifyListeners();
  }

  Future<void> clear() async {
    docs.clear();
    chunks.clear();
    _retriever = null;
    await _save();
    notifyListeners();
  }

  /// Embeds every chunk that has no vector (or one from another model).
  Future<void> embedMissing(NativeEngine embedder, String name) async {
    if (!embedder.isLoaded) return;
    if (embedderId != name) {
      for (final c in chunks) {
        c.vec = null;
      }
      embedderId = name;
    }
    final todo = chunks.where((c) => c.vec == null).toList();
    try {
      for (var i = 0; i < todo.length; i++) {
        progress = (i, todo.length, 'Membuat embedding ${i + 1}/${todo.length}');
        if (i % 4 == 0) notifyListeners();
        todo[i].vec = await embedder.embed(passageText(todo[i]));
      }
    } finally {
      progress = null;
      _retriever = null;
      await _save();
      notifyListeners();
    }
  }

  void setProgress((int, int, String)? p) {
    progress = p;
    notifyListeners();
  }

  /// Retrieval top-k (hybrid when the embedding model is loaded).
  Future<List<Hit>> search(String query, {NativeEngine? embedder, int k = 3, Set<DocKind>? kinds}) async {
    if (chunks.isEmpty) return const [];
    Float32List? qv;
    if (embedder != null && embedder.isLoaded && vectorCount > 0) {
      try {
        qv = await embedder.embed('query: $query');
      } catch (_) {
        qv = null;
      }
    }
    return retriever.search(query, queryVec: qv, k: k, kinds: kinds);
  }
}
