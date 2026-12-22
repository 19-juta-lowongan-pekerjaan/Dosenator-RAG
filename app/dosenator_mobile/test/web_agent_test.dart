// AI Agent pencari info: ranking of Wikipedia results, with a fake HTTP client
// (no network in tests).
import 'dart:convert';

import 'package:dosenator/nlp/text_utils.dart';
import 'package:dosenator/services/web_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _pages(List<(String, String)> pages) => {
      'query': {
        'pages': {
          for (final (i, (t, x)) in pages.indexed)
            '${i + 1}': {'title': t, 'extract': x, 'index': i + 1, 'fullurl': 'https://wiki/$t'},
        },
      },
    };

void main() {
  // as KnowledgeBase.topTerms gives it: stemmed index terms of the material
  final course = indexTerms('paradigma penelitian kualitatif kuantitatif metode wawancara observasi data sistem '
          'pengumpulan analisis')
      .toSet();

  test('picks the research sense of "triangulasi" through English Wikipedia', () async {
    final asked = <String>[];
    final client = MockClient((req) async {
      final q = req.url.queryParameters;
      final host = req.url.host;
      asked.add('$host ${q['gsrsearch'] ?? q['titles']}');
      if (q['prop'] == 'langlinks') {
        return http.Response(jsonEncode({
          'query': {
            'pages': {
              '1': {
                'title': 'Triangulasi',
                'langlinks': [
                  {'lang': 'en', '*': 'Triangulation'},
                ],
              },
            },
          },
        }), 200);
      }
      if (host.startsWith('id.')) {
        return http.Response(jsonEncode(_pages([
          ('Triangulasi', 'Dalam trigonometri dan geometri, triangulasi adalah proses mencari koordinat titik.'),
          // the real extract: mentions "data" and "metode", yet is about surveying
          ('Triangulasi (pengukuran)',
              'Triangulasi (pengukuran) merupakan proses penentuan lokasi suatu titik dengan mengukur sudut '
                  'berdasarkan data titik-titik tetap. Metode ini melibatkan sistem segitiga untuk mendapatkan '
                  'data di seluruh area pemetaan.'),
        ])), 200);
      }
      if (q['gsrsearch'] == 'triangulation data') {
        return http.Response(jsonEncode(_pages([
          ('Delaunay triangulation', 'In computational geometry, a Delaunay triangulation of a set of points.'),
          ('Triangulation (social science)',
              'In the social sciences, triangulation refers to the combination of several research methods '
                  'in the study of the same phenomenon, so qualitative and quantitative data can be compared.'),
        ])), 200);
      }
      return http.Response(jsonEncode({'batchcomplete': ''}), 200);
    });
    final agent = WebAgent(client: client);
    final r = await agent.search('Apa itu triangulasi data?', domain: course);
    expect(r.first.title, 'Triangulation (social science)');
    expect(r.where((s) => s.title.contains('pengukuran')), isEmpty);
    expect(agent.trace.last, contains('Triangulation (social science)'));
    // only keywords leave the phone
    expect(asked.every((a) => !a.contains('Apa itu')), isTrue);
  });

  test('an Indonesian article wins over an English one of the same sense', () async {
    final agent = WebAgent(client: MockClient((req) async {
      final q = req.url.queryParameters;
      if (q['generator'] != 'search') return http.Response(jsonEncode({'batchcomplete': ''}), 200);
      if (req.url.host.startsWith('id.')) {
        return http.Response(jsonEncode(_pages([
          ('Skala Likert',
              'Skala Likert adalah skala psikometrik yang umum digunakan dalam angket penelitian survei. '
                  'Responden menyatakan tingkat persetujuan; data kuantitatif ini dipakai dalam analisis.'),
        ])), 200);
      }
      return http.Response(jsonEncode(_pages([
        ('Likert scale', 'A Likert scale is a psychometric scale used in research questionnaires.'),
      ])), 200);
    }));
    final r = await agent.search('Apa itu skala Likert?', domain: course);
    expect(r.first.title, 'Skala Likert');
  });

  test('a rate limit is reported, not mistaken for "no result"', () async {
    final agent = WebAgent(client: MockClient((_) async => http.Response('too many requests', 429)));
    expect(await agent.search('Apa itu skala Likert?'), isEmpty);
    expect(agent.trace.last, contains('membatasi'));
  });

  test('a stopword in an article does not count as course vocabulary', () {
    // "wawancara mendalam" in the material stems to "dalam", a stopword
    final domain = indexTerms('wawancara mendalam').toSet();
    const s = WebSnippet('Triangulasi (pengukuran)', 'Diukur dalam suatu sudut.', 'u', 'id');
    expect(WebAgent.senseWords(s, domain), isEmpty);
  });
}
