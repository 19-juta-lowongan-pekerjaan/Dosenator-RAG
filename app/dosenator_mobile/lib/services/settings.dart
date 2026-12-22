import 'dart:io';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../engine/native_engine.dart';
import '../engine/prompt_format.dart';

class Settings {
  int threads = math.min(4, Platform.numberOfProcessors);
  int nCtx = 4096;
  double temperature = 0.6;
  double topP = 0.5;
  int maxTokens = 320;
  int topK = 3; // chunks retrieved
  int ctxWords = 90; // words kept per retrieved chunk (prompt stays short)
  bool webAgent = true;
  String? modelFile; // file name inside the models directory
  String styleOverride = 'auto'; // auto | classic | nas
  bool onboarded = false;

  GenParams get gen => GenParams(temperature: temperature, topP: topP, maxTokens: maxTokens);

  PromptStyle styleFor(String fileName) => switch (styleOverride) {
        'classic' => PromptStyle.classic,
        'nas' => PromptStyle.nas,
        _ => PromptStyle.guessFromFileName(fileName),
      };

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    threads = p.getInt('threads') ?? threads;
    nCtx = p.getInt('nCtx') ?? nCtx;
    temperature = p.getDouble('temperature') ?? temperature;
    topP = p.getDouble('topP') ?? topP;
    maxTokens = p.getInt('maxTokens') ?? maxTokens;
    topK = p.getInt('topK') ?? topK;
    ctxWords = p.getInt('ctxWords') ?? ctxWords;
    webAgent = p.getBool('webAgent') ?? webAgent;
    modelFile = p.getString('modelFile');
    styleOverride = p.getString('styleOverride') ?? styleOverride;
    onboarded = p.getBool('onboarded') ?? false;
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('threads', threads);
    await p.setInt('nCtx', nCtx);
    await p.setDouble('temperature', temperature);
    await p.setDouble('topP', topP);
    await p.setInt('maxTokens', maxTokens);
    await p.setInt('topK', topK);
    await p.setInt('ctxWords', ctxWords);
    await p.setBool('webAgent', webAgent);
    if (modelFile == null) {
      await p.remove('modelFile');
    } else {
      await p.setString('modelFile', modelFile!);
    }
    await p.setString('styleOverride', styleOverride);
    await p.setBool('onboarded', onboarded);
  }
}
