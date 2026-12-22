// DOSENATOR-RAG mobile — asisten mahasiswa dengan RWKV-V7 yang berjalan
// langsung di HP (self-hosted, embedded), RAG atas materi & chat kelas,
// dan AI Agent pencari info web.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/app_state.dart';
import 'services/assistant.dart';
import 'ui/analisis_page.dart';
import 'ui/konteks_page.dart';
import 'ui/model_page.dart';
import 'ui/tanya_page.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppState();
  app.init();
  runApp(DosenatorApp(app: app));
}

class AppScope extends InheritedNotifier<AppState> {
  AppScope({super.key, required AppState app, required this.assistant, required super.child})
      : super(notifier: app);
  final Assistant assistant;

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static Assistant assistantOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.assistant;
}

class DosenatorApp extends StatelessWidget {
  const DosenatorApp({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
    return AppScope(
      app: app,
      assistant: Assistant(app),
      child: MaterialApp(
        title: 'Dosenator',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const HomeShell(),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  void go(int i) => setState(() => _tab = i);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.initialized) {
      return const Scaffold(backgroundColor: C.navy, body: Center(child: CircularProgressIndicator(color: C.amber)));
    }
    final pages = [
      AnalisisPage(onGoTo: go),
      TanyaPage(onGoTo: go),
      const KonteksPage(),
      const ModelPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text.rich(
          TextSpan(children: [
            TextSpan(text: 'DOSENATOR'),
            TextSpan(text: '-RAG', style: TextStyle(color: C.amber)),
          ]),
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20, letterSpacing: -.3),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _ModelChip(onTap: () => go(3)),
          ),
        ],
      ),
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: 'Analisis'),
          NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Tanya'),
          NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Konteks'),
          NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory_rounded), label: 'Model'),
        ],
      ),
    );
  }
}

class _ModelChip extends StatelessWidget {
  const _ModelChip({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (color, text) = switch (app.llmStatus) {
      EngineStatus.ready => (C.green, _short(app.llmInfo?.desc ?? 'RWKV-V7')),
      EngineStatus.loading => (C.amber, 'memuat…'),
      EngineStatus.error => (C.red, 'gagal'),
      EngineStatus.none => (C.slate400, 'belum ada model'),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: C.slate800,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: C.slate700),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: C.slate300)),
        ]),
      ),
    );
  }

  static String _short(String desc) {
    // "rwkv7 450M Q8_0" -> "RWKV-V7 · 450M"
    final m = RegExp(r'(\d+(\.\d+)?[MB])').firstMatch(desc);
    return m == null ? 'RWKV-V7' : 'RWKV-V7 · ${m.group(1)}';
  }
}
