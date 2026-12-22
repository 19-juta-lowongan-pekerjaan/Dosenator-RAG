// Upload step (slides 03.1 & 03.4): PDF modules, WhatsApp chat exports
// (.txt or .zip) and plain-text notes -> text ready for chunking.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';

import '../nlp/wa_parser.dart';

class PdfText {
  PdfText(this.pages, this.emptyPages);
  final List<String> pages;
  final int emptyPages;
  int get wordCount => pages.fold(0, (s, p) => s + p.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length);
}

class Importers {
  static const _pdfChannel = MethodChannel('dosenator/pdf');

  /// Text of every page of a PDF, extracted on the device (PDFBox-Android,
  /// see android/.../MainActivity.kt). [onPage] reports progress.
  static Future<PdfText> pdf(Uint8List bytes, String name, {void Function(int, int)? onPage}) async {
    final Map<String, Object?> info;
    try {
      info = (await _pdfChannel.invokeMapMethod<String, Object?>('open', {'bytes': bytes}))!;
    } on MissingPluginException {
      throw UnsupportedError('ekstraksi PDF hanya tersedia di aplikasi Android');
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? 'PDF tidak bisa dibuka');
    }
    final id = info['id']! as int;
    final n = info['pages']! as int;
    try {
      final pages = <String>[];
      var empty = 0;
      for (var from = 1; from <= n; from += 4) {
        final to = from + 3 > n ? n : from + 3;
        onPage?.call(from, n);
        final got = await _pdfChannel.invokeListMethod<String>('text', {'id': id, 'from': from, 'to': to});
        for (final t in got ?? const <String>[]) {
          final text = tidyPdfText(t);
          if (text.isEmpty) empty++;
          pages.add(text);
        }
      }
      return PdfText(pages, empty);
    } finally {
      await _pdfChannel.invokeMethod<void>('close', {'id': id});
    }
  }

  /// Joins words split by a line-end hyphen and drops blank-line runs.
  static String tidyPdfText(String t) => t
      .replaceAll('\r\n', '\n')
      .replaceAllMapped(RegExp(r'(\p{L})-\n(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]}')
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  /// "modul2_paradigma-penelitian.pdf" -> "Modul 2 paradigma penelitian", so
  /// sources read like the slides ("Modul 2 · hlm. 3–5").
  static String prettyTitle(String fileName) {
    var t = fileName.replaceAll(RegExp(r'\.(pdf|txt|zip)$', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'[_\-.]+'), ' ');
    t = t.replaceAllMapped(RegExp(r'(\p{Ll})(\d)', unicode: true), (m) => '${m[1]} ${m[2]}');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) return fileName;
    return t[0].toUpperCase() + t.substring(1);
  }

  /// Decodes a text file (UTF-8, falling back to Latin-1).
  static String decodeText(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  /// WhatsApp "Export chat" produces a .txt, or a .zip with the .txt inside.
  static String? whatsAppTextFromZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? best;
    for (final f in archive.files) {
      if (!f.isFile || !f.name.toLowerCase().endsWith('.txt')) continue;
      if (best == null || f.size > best.size) best = f;
    }
    final data = best?.readBytes();
    return data == null ? null : decodeText(data);
  }

  /// Does this text look like a WhatsApp export?
  static bool looksLikeWhatsApp(String text) {
    final re = RegExp(r'^\u200e?\[?\d{1,4}[/.\-]\d{1,2}[/.\-]\d{1,4},?\s+\d{1,2}[:.]\d{2}', multiLine: true);
    return re.allMatches(text.length > 20000 ? text.substring(0, 20000) : text).length >= 3;
  }

  static WaParseResult parseWhatsApp(String text, {Map<String, String> roles = const {}}) =>
      WaParser.parse(text, roleOverrides: roles);
}
