// Retrieval step of the RAG pipeline: hybrid of BM25 (lexical) and cosine
// similarity of e5 embeddings (semantic), top-k.
import 'dart:math' as math;
import 'dart:typed_data';

import '../nlp/text_utils.dart';
import 'chunk.dart';

class Hit {
  Hit(this.chunk, this.score, {this.cosine, this.bm25 = 0, this.coverage = 0});
  final KChunk chunk;
  final double score; // 0..1 combined
  final double? cosine; // raw cosine (null without embeddings)
  final double bm25; // normalised 0..1
  final double coverage; // share of query terms found in the chunk
}

class Retriever {
  Retriever(this.chunks) {
    _build();
  }

  final List<KChunk> chunks;
  final Map<String, int> _df = {};
  final List<Map<String, int>> _tf = [];
  double _avgLen = 1;

  static const double k1 = 1.5, b = 0.75;

  void _build() {
    var total = 0;
    for (final c in chunks) {
      final terms = c.terms ??= indexTerms('${c.source} ${c.text}');
      final tf = <String, int>{};
      for (final t in terms) {
        tf[t] = (tf[t] ?? 0) + 1;
      }
      _tf.add(tf);
      for (final t in tf.keys) {
        _df[t] = (_df[t] ?? 0) + 1;
      }
      total += terms.length;
    }
    _avgLen = chunks.isEmpty ? 1 : math.max(1, total / chunks.length);
  }

  double _idf(String t) {
    final n = chunks.length, df = _df[t] ?? 0;
    return math.log(1 + (n - df + 0.5) / (df + 0.5));
  }

  /// Top-k chunks for [query]. [queryVec] enables the semantic part;
  /// [kinds] restricts the search (e.g. only course material).
  List<Hit> search(String query, {Float32List? queryVec, int k = 3, Set<DocKind>? kinds}) {
    if (chunks.isEmpty) return const [];
    final qTerms = indexTerms(query).toSet().toList();

    final bm = List<double>.filled(chunks.length, 0);
    final cov = List<double>.filled(chunks.length, 0);
    for (var i = 0; i < chunks.length; i++) {
      final tf = _tf[i];
      final len = chunks[i].terms!.length;
      var s = 0.0, found = 0;
      for (final t in qTerms) {
        final f = tf[t];
        if (f == null) continue;
        found++;
        s += _idf(t) * (f * (k1 + 1)) / (f + k1 * (1 - b + b * len / _avgLen));
      }
      bm[i] = s;
      cov[i] = qTerms.isEmpty ? 0 : found / qTerms.length;
    }
    final maxBm = bm.fold<double>(0, math.max);

    List<double>? cos;
    if (queryVec != null) {
      cos = List<double>.filled(chunks.length, -1);
      for (var i = 0; i < chunks.length; i++) {
        final v = chunks[i].vec;
        if (v == null || v.length != queryVec.length) continue;
        var d = 0.0;
        for (var j = 0; j < v.length; j++) {
          d += v[j] * queryVec[j];
        }
        cos[i] = d;
      }
    }
    double cosMin = 1, cosMax = -1;
    if (cos != null) {
      for (final c in cos) {
        if (c < -0.5) continue;
        cosMin = math.min(cosMin, c);
        cosMax = math.max(cosMax, c);
      }
    }

    final hits = <Hit>[];
    for (var i = 0; i < chunks.length; i++) {
      if (kinds != null && !kinds.contains(chunks[i].kind)) continue;
      final bmN = maxBm > 0 ? bm[i] / maxBm : 0.0;
      double score;
      double? c;
      if (cos != null && cos[i] > -0.5 && cosMax > cosMin) {
        c = cos[i];
        final cosN = (c - cosMin) / (cosMax - cosMin);
        score = 0.65 * cosN + 0.35 * bmN;
      } else {
        score = bmN * (0.5 + 0.5 * cov[i]);
      }
      hits.add(Hit(chunks[i], score, cosine: c, bm25: bmN, coverage: cov[i]));
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(k).where((h) => h.score > 0).toList();
  }

  /// Is the best hit good enough to answer from the course material alone?
  /// If not, the web agent is asked for extra context (slide 03.4).
  /// Content words of [query] that occur in no chunk at all: the material
  /// cannot explain a term it never mentions, however similar the rest is.
  List<String> unknownTerms(String query) => [
        for (final w in keywords(query))
          if (w.length >= 4 && !RegExp(r'^\d+$').hasMatch(w) && !_df.containsKey(stemId(w))) w,
      ];

  static bool confident(List<Hit> hits) {
    if (hits.isEmpty) return false;
    final top = hits.first;
    if (top.cosine != null) return top.cosine! >= 0.83 || (top.cosine! >= 0.80 && top.coverage >= 0.5);
    return top.coverage >= 0.6;
  }
}
