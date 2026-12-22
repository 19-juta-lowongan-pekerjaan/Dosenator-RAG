// Runs the native engine in a background isolate so the UI never freezes.
//
// One NativeEngine = one isolate = one loaded model. The app uses two: the
// RWKV-V7 chat model and the embedding model of the RAG retriever.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'llm_bindings.dart';
import 'text_stream.dart';

class GenParams {
  const GenParams({
    this.temperature = 0.7,
    this.topP = 0.5,
    this.topK = 0,
    this.presencePenalty = 0.3,
    this.frequencyPenalty = 0.3,
    this.repeatPenalty = 1.0,
    this.penaltyLastN = 256,
    this.maxTokens = 400,
    this.seed = 42,
  });

  final double temperature;
  final double topP;
  final int topK;
  final double presencePenalty;
  final double frequencyPenalty;
  final double repeatPenalty;
  final int penaltyLastN;
  final int maxTokens;
  final int seed;

  GenParams copyWith({double? temperature, double? topP, int? maxTokens, int? seed}) => GenParams(
        temperature: temperature ?? this.temperature,
        topP: topP ?? this.topP,
        topK: topK,
        presencePenalty: presencePenalty,
        frequencyPenalty: frequencyPenalty,
        repeatPenalty: repeatPenalty,
        penaltyLastN: penaltyLastN,
        maxTokens: maxTokens ?? this.maxTokens,
        seed: seed ?? this.seed,
      );

  List<Object> _toList() => [
        temperature, topP, topK, presencePenalty, frequencyPenalty, repeatPenalty, //
        penaltyLastN, maxTokens, seed,
      ];
}

class ModelInfo {
  ModelInfo(this.json, this.systemInfo);

  final Map<String, dynamic> json;
  final String systemInfo;

  String get arch => json['arch'] as String? ?? '?';
  String get name => json['name'] as String? ?? '';
  String get desc => json['desc'] as String? ?? '';
  int get nParams => (json['n_params'] as num?)?.toInt() ?? 0;
  int get sizeBytes => (json['size_bytes'] as num?)?.toInt() ?? 0;
  int get nEmbd => (json['n_embd'] as num?)?.toInt() ?? 0;
  int get nLayer => (json['n_layer'] as num?)?.toInt() ?? 0;
  int get nVocab => (json['n_vocab'] as num?)?.toInt() ?? 0;
  int get nCtx => (json['n_ctx'] as num?)?.toInt() ?? 0;
  int get stateBytes => (json['state_bytes'] as num?)?.toInt() ?? 0;
  bool get recurrent => json['recurrent'] == true;
}

class GenStats {
  const GenStats({
    required this.promptTokens,
    required this.promptMs,
    required this.genTokens,
    required this.genMs,
    required this.stopReason,
  });

  final int promptTokens;
  final double promptMs;
  final int genTokens;
  final double genMs;
  final String stopReason; // eog | stop | max | cancel | ctx

  double get prefillTps => promptMs > 0 ? promptTokens * 1000 / promptMs : 0;
  double get genTps => genMs > 0 ? genTokens * 1000 / genMs : 0;
}

sealed class GenEvent {}

class GenPrefilled extends GenEvent {
  GenPrefilled(this.promptTokens);
  final int promptTokens;
}

class GenText extends GenEvent {
  GenText(this.text);
  final String text;
}

class GenDone extends GenEvent {
  GenDone(this.stats);
  final GenStats stats;
}

class GenFailed extends GenEvent {
  GenFailed(this.message);
  final String message;
}

class NativeEngine {
  NativeEngine({this.libPath});

  /// Explicit library path (CLI tests). Null = platform default.
  final String? libPath;

  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  int _nextId = 1;
  final Map<int, Completer<Object?>> _calls = {};
  final Map<int, StreamController<GenEvent>> _streams = {};

  final Pointer<Int32> _cancelFlag = calloc<Int32>();
  late final LlmBindings _main = LlmBindings.open(libPath);
  int _handle = 0;
  ModelInfo? info;

  bool get isLoaded => _handle != 0;

  Future<void> _ensureWorker() async {
    if (_toWorker != null) return;
    final rp = ReceivePort();
    _fromWorker = rp;
    final ready = Completer<SendPort>();
    rp.listen((msg) {
      if (msg is SendPort) {
        ready.complete(msg);
        return;
      }
      final m = msg as List;
      final id = m[0] as int;
      final kind = m[1] as String;
      switch (kind) {
        case 'ok':
          _calls.remove(id)?.complete(m[2]);
        case 'err':
          _calls.remove(id)?.completeError(EngineException(m[2] as String));
        case 'prefill':
          _streams[id]?.add(GenPrefilled(m[2] as int));
        case 'text':
          _streams[id]?.add(GenText(m[2] as String));
        case 'done':
          final s = m[2] as List;
          _streams.remove(id)
            ?..add(GenDone(GenStats(
              promptTokens: (s[1] as num).toInt(),
              promptMs: (s[0] as num).toDouble(),
              genTokens: (s[3] as num).toInt(),
              genMs: (s[2] as num).toDouble(),
              stopReason: s[4] as String,
            )))
            ..close();
        case 'fail':
          _streams.remove(id)
            ?..add(GenFailed(m[2] as String))
            ..close();
      }
    });
    _isolate = await Isolate.spawn(_workerMain, [rp.sendPort, libPath], debugName: 'dosenator-engine');
    _toWorker = await ready.future;
  }

  Future<Object?> _call(String op, List<Object?> args) async {
    await _ensureWorker();
    final id = _nextId++;
    final c = Completer<Object?>();
    _calls[id] = c;
    _toWorker!.send([id, op, ...args]);
    return c.future;
  }

  Future<ModelInfo> load(String path, {int nCtx = 4096, int threads = 4, bool embedding = false}) async {
    await unload();
    final r = await _call('load', [path, nCtx, threads, embedding ? 1 : 0]) as List;
    _handle = r[0] as int;
    info = ModelInfo(jsonDecode(r[1] as String) as Map<String, dynamic>, r[2] as String);
    return info!;
  }

  Future<void> unload() async {
    if (_handle == 0) return;
    final h = _handle;
    _handle = 0;
    info = null;
    await _call('free', [h]);
  }

  /// Streams the answer for [prompt]. Call [cancel] to stop early.
  Stream<GenEvent> generate(String prompt, GenParams params, List<String> stops) {
    final ctrl = StreamController<GenEvent>();
    () async {
      if (_handle == 0) {
        ctrl
          ..add(GenFailed('Model belum dimuat'))
          ..close();
        return;
      }
      await _ensureWorker();
      _cancelFlag.value = 0;
      final id = _nextId++;
      _streams[id] = ctrl;
      _toWorker!.send([id, 'gen', _handle, prompt, params._toList(), stops, _cancelFlag.address]);
    }();
    return ctrl.stream;
  }

  void cancel() {
    _cancelFlag.value = 1;
    if (_handle != 0) _main.cancel(Pointer<Void>.fromAddress(_handle));
  }

  Future<Float32List> embed(String text) async {
    final r = await _call('embed', [_handle, text]);
    return r as Float32List;
  }

  Future<int> tokenCount(String text) async => await _call('count', [_handle, text]) as int;

  Future<void> dispose() async {
    await unload();
    _isolate?.kill(priority: Isolate.immediate);
    _fromWorker?.close();
    _isolate = null;
    _toWorker = null;
    calloc.free(_cancelFlag);
  }
}

class EngineException implements Exception {
  EngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------
// Worker isolate
// ---------------------------------------------------------------------------

void _workerMain(List<Object?> args) {
  final toMain = args[0] as SendPort;
  final b = LlmBindings.open(args[1] as String?);
  b.backendInit(nullptr);
  final inbox = ReceivePort();
  toMain.send(inbox.sendPort);

  inbox.listen((msg) {
    final m = msg as List;
    final id = m[0] as int;
    final op = m[1] as String;
    try {
      switch (op) {
        case 'load':
          toMain.send([id, 'ok', _load(b, m[2] as String, m[3] as int, m[4] as int, m[5] as int)]);
        case 'free':
          b.free(Pointer<Void>.fromAddress(m[2] as int));
          toMain.send([id, 'ok', null]);
        case 'count':
          toMain.send([id, 'ok', _count(b, m[2] as int, m[3] as String)]);
        case 'embed':
          toMain.send([id, 'ok', _embed(b, m[2] as int, m[3] as String)]);
        case 'gen':
          _generate(b, toMain, id, m[2] as int, m[3] as String, m[4] as List, (m[5] as List).cast<String>(),
              Pointer<Int32>.fromAddress(m[6] as int));
      }
    } catch (e) {
      toMain.send([id, op == 'gen' ? 'fail' : 'err', e.toString()]);
    }
  });
}

List<Object> _load(LlmBindings b, String path, int nCtx, int threads, int embedding) {
  final cPath = path.toNativeUtf8();
  final err = calloc<Uint8>(1024);
  try {
    final h = b.load(cPath, nCtx, threads, embedding, err.cast<Utf8>(), 1024);
    if (h == nullptr) {
      throw EngineException(err.cast<Utf8>().toDartString());
    }
    final buf = calloc<Uint8>(2048);
    final n = b.info(h, buf.cast<Utf8>(), 2048);
    final json = n > 0 ? buf.cast<Utf8>().toDartString(length: n) : '{}';
    calloc.free(buf);
    return [h.address, json, b.systemInfo()];
  } finally {
    calloc.free(cPath);
    calloc.free(err);
  }
}

int _count(LlmBindings b, int handle, String text) {
  final c = text.toNativeUtf8();
  try {
    return b.tokenCount(Pointer<Void>.fromAddress(handle), c);
  } finally {
    calloc.free(c);
  }
}

Float32List _embed(LlmBindings b, int handle, String text) {
  if (handle == 0) throw EngineException('Model embedding belum dimuat');
  const maxDim = 4096;
  final c = text.toNativeUtf8();
  final out = calloc<Float>(maxDim);
  try {
    final n = b.embed(Pointer<Void>.fromAddress(handle), c, out, maxDim);
    if (n <= 0) throw EngineException('Embedding gagal ($n)');
    return Float32List.fromList(out.asTypedList(n));
  } finally {
    calloc.free(c);
    calloc.free(out);
  }
}

void _generate(LlmBindings b, SendPort toMain, int id, int handle, String prompt, List p,
    List<String> stops, Pointer<Int32> cancelFlag) {
  final h = Pointer<Void>.fromAddress(handle);
  final cPrompt = prompt.toNativeUtf8();
  final buf = calloc<Uint8>(256);
  final stats = calloc<Double>(4);
  var reason = 'max';
  try {
    final n = b.begin(h, cPrompt, (p[0] as num).toDouble(), (p[1] as num).toDouble(), p[2] as int,
        (p[3] as num).toDouble(), (p[4] as num).toDouble(), (p[5] as num).toDouble(), p[6] as int, p[8] as int);
    if (n == dzAborted) {
      reason = 'cancel';
    } else if (n == dzCtxFull) {
      toMain.send([id, 'fail', 'Prompt terlalu panjang untuk konteks model']);
      return;
    } else if (n < 0) {
      toMain.send([id, 'fail', 'Prefill gagal ($n)']);
      return;
    } else {
      toMain.send([id, 'prefill', n]);
      final utf = Utf8Stream();
      final matcher = StopMatcher(stops);
      final maxTokens = p[7] as int;
      for (var i = 0; i < maxTokens; i++) {
        if (cancelFlag.value != 0) {
          reason = 'cancel';
          break;
        }
        final r = b.next(h, buf, 256);
        if (r == dzEog) {
          reason = 'eog';
          break;
        } else if (r == dzAborted) {
          reason = 'cancel';
          break;
        } else if (r == dzCtxFull) {
          reason = 'ctx';
          break;
        } else if (r < 0) {
          toMain.send([id, 'fail', 'Generasi gagal ($r)']);
          return;
        }
        final text = matcher.push(utf.add(buf.asTypedList(r)));
        if (text.isNotEmpty) toMain.send([id, 'text', text]);
        if (matcher.stopped) {
          reason = 'stop';
          break;
        }
      }
      final tail = matcher.push(utf.flush()) + matcher.flush();
      if (tail.isNotEmpty) toMain.send([id, 'text', tail]);
    }
    b.stats(h, stats);
    toMain.send([
      id,
      'done',
      [stats[0], stats[1], stats[2], stats[3], reason],
    ]);
  } finally {
    calloc.free(cPrompt);
    calloc.free(buf);
    calloc.free(stats);
  }
}
