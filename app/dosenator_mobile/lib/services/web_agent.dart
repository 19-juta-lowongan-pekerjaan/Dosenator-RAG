// "AI Agent pencari info" (slides 00 & 03.4): when the course material does
// not cover a term, look it up on the web and add the result to the prompt.
// Uses the public Wikipedia API: no key, and only the extracted keywords of
// the question leave the phone.
//
// The agent loop: search Indonesian Wikipedia -> keep results whose title
// names the term and whose text holds the question's keywords -> when none
// fits the course, search English Wikipedia too, also reformulated through
// the article's language link ("Triangulasi" -> "Triangulation" + "data") ->
// rank every candidate by keywords + academic words + the vocabulary of the
// uploaded material. Wrong senses of a word (triangulation in geometry vs. in
// research) lose to the one that matches the course.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../nlp/text_utils.dart';

class WebSnippet {
  const WebSnippet(this.title, this.text, this.url, this.lang);
  final String title;
  final String text;
  final String url;
  final String lang;
}

class WebAgent {
  WebAgent({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  /// Steps of the last search, for the UI ("cari id → ganti ke en …").
  final List<String> trace = [];

  /// Words that tell an academic sense apart (research methods course).
  static const academicHints = {
    'penelitian', 'riset', 'metode', 'data', 'sosial', 'ilmiah', 'kualitatif', 'kuantitatif', 'analisis',
    'research', 'method', 'methods', 'study', 'studies', 'social', 'science', 'sciences', 'qualitative',
    'quantitative', 'analysis',
  };

  /// [domain]: course vocabulary (see KnowledgeBase.topTerms) used to rank
  /// the senses of a word.
  Future<List<WebSnippet>> search(String question, {int max = 2, Set<String> domain = const {}}) async {
    trace.clear();
    final kw = keywords(question, max: 5);
    if (kw.isEmpty) return const [];
    bool fits(WebSnippet s, List<String> words) => titleHit(s, words) && relevance(s, words) >= .5;
    // the question's own words say nothing about which sense is meant
    final own = {for (final w in kw) stemId(w)};
    int sense(WebSnippet s) => senseWords(s, domain, exclude: own).length;
    // Indonesian wins ties: the answer is written in Indonesian
    double score(WebSnippet s, List<String> words) => 2 * relevance(s, words) + sense(s) + (s.lang == 'id' ? 1 : 0);
    final found = <(WebSnippet, double)>[];
    try {
      // 1. Indonesian Wikipedia.
      trace.add('id: ${kw.join(' ')}');
      final id = await _wiki('id', kw.join(' '), 5);
      for (final s in id.where((s) => fits(s, kw))) {
        found.add((s, score(s, kw)));
      }
      // 2. English as well, always: the terms themselves (often English
      //    already: "purposive sampling") and a translation through the
      //    language link of the Indonesian article ("Triangulasi" ->
      //    "Triangulation"). Word overlap alone cannot tell the senses apart
      //    beforehand (geometry's triangulation also mentions "metode" and
      //    "data"), so both languages compete in the ranking below.
      {
        trace.add('en: ${kw.join(' ')}');
        for (final s in (await _wiki('en', kw.join(' '), 4)).where((s) => fits(s, kw))) {
          found.add((s, score(s, kw)));
        }
        final head = id.where((s) => _has(s.title, kw.first)).firstOrNull;
        final enTitle = head == null ? null : await _langLink('id', head.title, 'en');
        if (enTitle != null) {
          final enHead = enTitle.replaceAll(RegExp(r'\s*\(.*\)$'), '').toLowerCase();
          final enKw = [enHead, ...kw.skip(1).where((w) => !_has(head!.title, w))];
          trace.add('en: ${enKw.join(' ')}');
          for (final s in (await _wiki('en', enKw.join(' '), 5)).where((s) => fits(s, enKw))) {
            found.add((s, score(s, enKw)));
          }
        }
      }
    } on WebLimited {
      trace.add('Wikipedia sedang membatasi permintaan, coba lagi sebentar');
      if (found.isEmpty) return const [];
    } catch (_) {
      trace.add('gagal terhubung');
      if (found.isEmpty) return const [];
    }
    final seen = <String>{};
    final ranked = found.where((f) => seen.add(f.$1.url)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
    // a second result only when it is about as good as the first
    final picked = [
      for (final (i, f) in ranked.indexed)
        if (i < max && (i == 0 || f.$2 >= ranked.first.$2 * .75)) f.$1,
    ];
    trace.add(picked.isEmpty ? 'tidak ada yang relevan' : 'pilih: ${picked.map((s) => s.title).join(', ')}');
    return picked;
  }

  /// Does the title name at least one keyword of the question?
  static bool titleHit(WebSnippet s, List<String> kw) => kw.any((w) => _has(s.title, w));

  /// Distinct words of a result that point to the course's sense of a term:
  /// academic words (both languages) and the uploaded material's vocabulary,
  /// minus the question's own words. Stems, so "metode" counts once.
  static Set<String> senseWords(WebSnippet s, Set<String> domain, {Set<String> exclude = const {}}) {
    // stopwords out first: "dalam" would otherwise match the stem of "mendalam"
    final words = wordTokens('${s.title} ${s.text}'.toLowerCase()).where((t) => !stopwords.contains(t)).toSet();
    final stems = words.map(stemId).toSet();
    return {
      for (final h in academicHints)
        if (words.contains(h)) stemId(h),
      for (final d in domain)
        if (stems.contains(d)) d,
    }.difference(exclude);
  }

  /// Share of the question keywords that appear in a result (stemmed).
  static double relevance(WebSnippet s, List<String> kw) {
    if (kw.isEmpty) return 0;
    final text = '${s.title} ${s.text}';
    return kw.where((w) => _has(text, w)).length / kw.length;
  }

  static bool _has(String text, String word) {
    final w = stemId(word.toLowerCase());
    return wordTokens(text.toLowerCase()).any((t) => t == word || stemId(t) == w || t.startsWith(w));
  }

  Future<String?> _langLink(String lang, String title, String to) async {
    final uri = Uri.https('$lang.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'format': 'json',
      'titles': title,
      'prop': 'langlinks',
      'lllang': to,
      'redirects': '1',
    });
    final res = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final pages = (jsonDecode(utf8.decode(res.bodyBytes))['query']?['pages'] as Map<String, dynamic>?)?.values;
    final links = pages?.firstOrNull?['langlinks'] as List<dynamic>?;
    return links?.firstOrNull?['*'] as String?;
  }

  static const _headers = {'User-Agent': 'dosenator-mobile/1.0 (student project)'};

  Future<List<WebSnippet>> _wiki(String lang, String query, int max) async {
    final uri = Uri.https('$lang.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'format': 'json',
      'generator': 'search',
      'gsrsearch': query,
      'gsrlimit': '$max',
      'prop': 'extracts|info',
      'inprop': 'url',
      'exintro': '1',
      'explaintext': '1',
      'exsentences': '4',
      'redirects': '1',
      'utf8': '1',
    });
    final res = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 8));
    if (res.statusCode == 429) throw const WebLimited();
    if (res.statusCode != 200) return const [];
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final pages = (j['query'] as Map<String, dynamic>?)?['pages'] as Map<String, dynamic>?;
    if (pages == null) return const [];
    final list = pages.values.cast<Map<String, dynamic>>().toList()
      ..sort((a, b) => ((a['index'] as num?) ?? 0).compareTo((b['index'] as num?) ?? 0));
    return [
      for (final p in list)
        if ((p['extract'] as String? ?? '').trim().length > 40)
          WebSnippet(
            p['title'] as String,
            (p['extract'] as String).replaceAll(RegExp(r'\s+'), ' ').trim(),
            p['fullurl'] as String? ?? 'https://$lang.wikipedia.org',
            lang,
          ),
    ];
  }
}

/// HTTP 429 from Wikipedia: too many requests from this network.
class WebLimited implements Exception {
  const WebLimited();
}
