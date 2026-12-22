// Chat formats understood by the RWKV-V7 G1 models.

enum PromptStyle {
  /// G1 .. G1m: "User: ...\n\nAssistant: <think></think"
  classic,

  /// G1n (Dec 2026, "NAS"): "User✿...✿\nBot✿<think></think"
  nas;

  String get label => switch (this) {
        PromptStyle.classic => 'Classic (User/Assistant)',
        PromptStyle.nas => 'NAS ✿ (G1n)',
      };

  static PromptStyle guessFromFileName(String name) {
    final n = name.toLowerCase();
    return n.contains('g1n') ? PromptStyle.nas : PromptStyle.classic;
  }
}

class RwkvPrompt {
  /// Builds a single-turn prompt. [history] holds earlier (user, assistant)
  /// pairs. Thinking is switched off (faster on a phone) by pre-filling an
  /// empty reasoning block; the model then completes the closing `>`.
  /// [answerPrefix] is pre-filled after it to steer the output format.
  static String build(
    PromptStyle style, {
    String? system,
    required String user,
    List<(String, String)> history = const [],
    String answerPrefix = '',
  }) {
    String clean(String s) => s.replaceAll('\r', '').replaceAll(RegExp(r'\n{2,}'), '\n').trim();
    final b = StringBuffer();
    switch (style) {
      case PromptStyle.classic:
        if (system != null && system.isNotEmpty) b.write('System: ${clean(system)}\n\n');
        for (final (u, a) in history) {
          b.write('User: ${clean(u)}\n\nAssistant: ${clean(a)}\n\n');
        }
        b.write('User: ${clean(user)}\n\nAssistant: <think></think');
      case PromptStyle.nas:
        if (system != null && system.isNotEmpty) b.write('System✿${clean(system)}✿\n');
        for (final (u, a) in history) {
          b.write('User✿${clean(u)}✿\nBot✿${clean(a)}✿\n');
        }
        b.write('User✿${clean(user)}✿\nBot✿<think></think');
    }
    if (answerPrefix.isNotEmpty) b.write('>$answerPrefix');
    return b.toString();
  }

  static List<String> stops(PromptStyle style) => switch (style) {
        PromptStyle.classic => const ['\n\nUser:', '\nUser:', '\n\nSystem:', '\n\nAssistant:'],
        PromptStyle.nas => const ['✿', '\nUser:', '\n### User'],
      };
}
