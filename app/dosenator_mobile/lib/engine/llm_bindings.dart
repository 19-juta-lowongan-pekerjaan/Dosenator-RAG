// dart:ffi bindings for native/dosenator_llm.h (the on-device RWKV-V7 engine).
//
// Pure Dart (no Flutter import) so it also runs in worker isolates and in the
// command-line smoke test (tool/engine_smoke.dart).
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

const int dzEog = -1;
const int dzError = -2;
const int dzAborted = -3;
const int dzCtxFull = -4;

typedef _BackendInitC = Void Function(Pointer<Utf8>);
typedef _BackendInitD = void Function(Pointer<Utf8>);
typedef _SystemInfoC = Pointer<Utf8> Function();
typedef _LoadC = Pointer<Void> Function(Pointer<Utf8>, Int32, Int32, Int32, Pointer<Utf8>, Int32);
typedef _LoadD = Pointer<Void> Function(Pointer<Utf8>, int, int, int, Pointer<Utf8>, int);
typedef _FreeC = Void Function(Pointer<Void>);
typedef _FreeD = void Function(Pointer<Void>);
typedef _InfoC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32);
typedef _InfoD = int Function(Pointer<Void>, Pointer<Utf8>, int);
typedef _TokenCountC = Int32 Function(Pointer<Void>, Pointer<Utf8>);
typedef _TokenCountD = int Function(Pointer<Void>, Pointer<Utf8>);
typedef _BeginC = Int32 Function(
    Pointer<Void>, Pointer<Utf8>, Float, Float, Int32, Float, Float, Float, Int32, Uint32);
typedef _BeginD = int Function(
    Pointer<Void>, Pointer<Utf8>, double, double, int, double, double, double, int, int);
typedef _NextC = Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32);
typedef _NextD = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _StatsC = Void Function(Pointer<Void>, Pointer<Double>);
typedef _StatsD = void Function(Pointer<Void>, Pointer<Double>);
typedef _EmbedC = Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, Int32);
typedef _EmbedD = int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, int);

class LlmBindings {
  LlmBindings(this.lib)
      : backendInit = lib.lookupFunction<_BackendInitC, _BackendInitD>('dz_backend_init'),
        _systemInfo = lib.lookupFunction<_SystemInfoC, _SystemInfoC>('dz_system_info'),
        load = lib.lookupFunction<_LoadC, _LoadD>('dz_load'),
        free = lib.lookupFunction<_FreeC, _FreeD>('dz_free'),
        info = lib.lookupFunction<_InfoC, _InfoD>('dz_info'),
        tokenCount = lib.lookupFunction<_TokenCountC, _TokenCountD>('dz_token_count'),
        begin = lib.lookupFunction<_BeginC, _BeginD>('dz_begin'),
        next = lib.lookupFunction<_NextC, _NextD>('dz_next'),
        cancel = lib.lookupFunction<_FreeC, _FreeD>('dz_cancel'),
        stats = lib.lookupFunction<_StatsC, _StatsD>('dz_stats'),
        embed = lib.lookupFunction<_EmbedC, _EmbedD>('dz_embed');

  final DynamicLibrary lib;
  final _BackendInitD backendInit;
  final _SystemInfoC _systemInfo;
  final _LoadD load;
  final _FreeD free;
  final _InfoD info;
  final _TokenCountD tokenCount;
  final _BeginD begin;
  final _NextD next;
  final _FreeD cancel;
  final _StatsD stats;
  final _EmbedD embed;

  String systemInfo() => _systemInfo().toDartString();

  /// Opens the engine library. [overridePath] is used by the CLI smoke test.
  static LlmBindings open([String? overridePath]) {
    overridePath ??= Platform.environment['DOSENATOR_LLM_LIB']; // tests on desktop
    final DynamicLibrary lib;
    if (overridePath != null) {
      lib = DynamicLibrary.open(overridePath);
    } else if (Platform.isAndroid || Platform.isLinux) {
      lib = DynamicLibrary.open('libdosenator_llm.so');
    } else if (Platform.isWindows) {
      lib = DynamicLibrary.open('dosenator_llm.dll');
    } else {
      lib = DynamicLibrary.process(); // iOS/macOS: statically linked
    }
    return LlmBindings(lib);
  }
}
