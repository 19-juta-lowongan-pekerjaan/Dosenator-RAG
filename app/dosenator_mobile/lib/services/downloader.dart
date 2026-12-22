// Resumable download of model files (HTTP Range) into app storage.
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

class DownloadProgress {
  const DownloadProgress(this.received, this.total, this.bytesPerSec);
  final int received;
  final int total;
  final double bytesPerSec;
  double get fraction => total > 0 ? received / total : 0;
}

class Downloader {
  http.Client? _client;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _client?.close();
  }

  /// Downloads [url] to [dest] (via `dest.part`, resumed if present).
  /// Dropped connections and stalls are retried, continuing where the
  /// partial file ends.
  Future<void> download(String url, File dest,
      {int? expectedSize, void Function(DownloadProgress)? onProgress, int retries = 6}) async {
    _cancelled = false;
    for (var attempt = 0;; attempt++) {
      try {
        await _attempt(url, dest, expectedSize: expectedSize, onProgress: onProgress);
        return;
      } on DownloadCancelled {
        rethrow;
      } catch (e) {
        if (_cancelled) throw const DownloadCancelled();
        final transient = e is http.ClientException ||
            e is SocketException ||
            e is TimeoutException ||
            e is _Incomplete ||
            (e is HttpException && e.message.startsWith('HTTP 5'));
        if (!transient || attempt >= retries) rethrow;
        await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
        if (_cancelled) throw const DownloadCancelled();
      }
    }
  }

  Future<void> _attempt(String url, File dest, {int? expectedSize, void Function(DownloadProgress)? onProgress}) async {
    final part = File('${dest.path}.part');
    await dest.parent.create(recursive: true);
    var have = await part.exists() ? await part.length() : 0;

    final client = _client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'dosenator-mobile/1.0';
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final res = await client.send(req);
      if (res.statusCode == 200) {
        have = 0; // server ignored the range: start over
      } else if (res.statusCode == 416 && expectedSize != null && have == expectedSize) {
        await part.rename(dest.path);
        return;
      } else if (res.statusCode != 206) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      final total = expectedSize ?? (res.contentLength != null ? res.contentLength! + have : 0);
      final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      var received = have;
      final sw = Stopwatch()..start();
      var lastTick = 0, lastBytes = received;
      var speed = 0.0;
      try {
        await for (final chunk in res.stream.timeout(const Duration(seconds: 45))) {
          if (_cancelled) break;
          sink.add(chunk);
          received += chunk.length;
          final ms = sw.elapsedMilliseconds;
          if (ms - lastTick >= 400) {
            speed = (received - lastBytes) * 1000 / (ms - lastTick);
            lastTick = ms;
            lastBytes = received;
            onProgress?.call(DownloadProgress(received, total, speed));
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      if (_cancelled) throw const DownloadCancelled();
      if (expectedSize != null && received != expectedSize) {
        throw _Incomplete(received, expectedSize);
      }
      onProgress?.call(DownloadProgress(received, total, speed));
      if (await dest.exists()) await dest.delete();
      await part.rename(dest.path);
    } on http.ClientException {
      if (_cancelled) throw const DownloadCancelled();
      rethrow;
    } finally {
      client.close();
      _client = null;
    }
  }
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
  @override
  String toString() => 'Unduhan dibatalkan';
}

class _Incomplete implements Exception {
  const _Incomplete(this.received, this.expected);
  final int received;
  final int expected;
  @override
  String toString() => 'unduhan tidak lengkap ($received dari $expected byte)';
}

/// Short message for the UI: no signed CDN URLs, no stack of wrappers.
String downloadErrorText(Object e, {int partBytes = 0}) {
  final saved = partBytes > 0 ? ' Ketuk "Lanjutkan" untuk meneruskan.' : '';
  if (e is http.ClientException || e is SocketException || e is TimeoutException || e is _Incomplete) {
    return 'Koneksi terputus.$saved';
  }
  if (e is HttpException) return 'Server menolak (${e.message}).$saved';
  return e.toString().replaceAll(RegExp(r'https?://\S+'), '').replaceAll(RegExp(r',?\s*uri=\s*$'), '').trim();
}
