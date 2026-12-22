// Rule-based reading of a lecturer's message: urgency score, deadline
// phrases, requested actions and hidden instructions behind polite wording.
// Works without the model; the RWKV-V7 answer adds the explanation on top.

class Signal {
  const Signal(this.label, this.weight, this.kind);
  final String label;
  final int weight;
  final String kind; // waktu | tegas | tindakan | tersirat | konsekuensi | info
}

class UrgencyResult {
  UrgencyResult({
    required this.score,
    required this.signals,
    required this.deadlines,
    required this.actions,
    required this.hiddenInstruction,
  });

  final int score; // 0..100
  final List<Signal> signals;
  final List<String> deadlines;
  final List<String> actions;
  final String? hiddenInstruction; // e.g. "minta revisi"

  String get level => levelFor(score);

  static String levelFor(int s) {
    if (s >= 70) return 'Tinggi';
    if (s >= 55) return 'Sedang–Tinggi';
    if (s >= 42) return 'Sedang';
    if (s >= 28) return 'Rendah–Sedang';
    return 'Rendah';
  }

  /// Blend with the model's own judgement (if it gave one).
  UrgencyResult blend(String? llmLevel) {
    if (llmLevel == null) return this;
    final l = llmLevel.toLowerCase();
    final v = l.contains('tinggi') && l.contains('sedang')
        ? 62
        : l.contains('tinggi')
            ? 82
            : l.contains('sedang')
                ? 50
                : l.contains('rendah')
                    ? 22
                    : -1;
    if (v < 0) return this;
    return UrgencyResult(
      score: ((score * 0.6) + (v * 0.4)).round(),
      signals: signals,
      deadlines: deadlines,
      actions: actions,
      hiddenInstruction: hiddenInstruction,
    );
  }

  /// Short rule-based reading, shown when no model is loaded.
  String fallbackMeaning() {
    final b = StringBuffer();
    if (hiddenInstruction != null) {
      b.write('Walau bahasanya halus, ini sebenarnya $hiddenInstruction. ');
    } else if (actions.isNotEmpty) {
      b.write('Pesan ini berisi instruksi untuk ${actions.join(', ')}. ');
    } else {
      b.write('Pesan ini lebih bersifat informasi; tidak ada perintah yang tegas. ');
    }
    if (deadlines.isNotEmpty) b.write('Perhatikan tenggatnya: ${deadlines.join(', ')}.');
    return b.toString().trim();
  }
}

class UrgencyAnalyzer {
  static final List<(RegExp, Signal)> _rules = [
    // waktu / tenggat
    (RegExp(r'\b(hari ini|malam ini|siang ini|sore ini|pagi ini|sekarang juga)\b'), const Signal('tenggat hari ini', 30, 'waktu')),
    (RegExp(r'\bbesok\b'), const Signal('tenggat besok', 24, 'waktu')),
    (RegExp(r'\blusa\b'), const Signal('tenggat lusa', 15, 'waktu')),
    (RegExp(r'\bminggu ini\b|\bpekan ini\b'), const Signal('tenggat minggu ini', 14, 'waktu')),
    (RegExp(r'\bminggu depan\b|\bpekan depan\b|\bpertemuan (berikut|selanjut|depan)'), const Signal('tenggat minggu depan', 8, 'waktu')),
    (RegExp(r'\b(senin|selasa|rabu|kamis|jumat|jum.at|sabtu|minggu)\b(?! (ini|depan|lalu))'), const Signal('menyebut hari', 9, 'waktu')),
    (RegExp(r'\b(tanggal|tgl)\s*\d{1,2}|\b\d{1,2}[/-]\d{1,2}([/-]\d{2,4})?\b|\b\d{1,2} (jan|feb|mar|apr|mei|jun|jul|agu|agt|sep|okt|nov|des)'), const Signal('menyebut tanggal', 12, 'waktu')),
    (RegExp(r'\b(jam|pukul)\s*\d{1,2}([.:]\d{2})?|\b\d{1,2}[.:]\d{2}\s*(wib|wita|wit)?\b'), const Signal('menyebut jam', 10, 'waktu')),
    (RegExp(r'sebelum (di)?kumpul\w*|sebelum (deadline|uts|uas|presentasi|sidang)|sebelum (masuk )?kelas'), const Signal('harus beres sebelum tenggat', 12, 'waktu')),
    // ketegasan
    (RegExp(r'\b(segera|secepatnya|asap|mendesak|urgent)\b'), const Signal('minta segera', 18, 'tegas')),
    (RegExp(r'\b(wajib|harus|diharuskan|diwajibkan)\b'), const Signal('kata wajib/harus', 14, 'tegas')),
    (RegExp(r'\b(deadline|batas (waktu|akhir)|paling lambat|terakhir)\b'), const Signal('ada batas waktu', 16, 'tegas')),
    (RegExp(r'\b(penting|perhatian|diingatkan kembali|mengingatkan)\b'), const Signal('ditandai penting', 8, 'tegas')),
    // konsekuensi
    (RegExp(r'tidak (akan )?(di)?terima|tidak dinilai|nilai(nya)? (0|nol|e|kosong)|dianggap (tidak|alpa|absen)|tidak lulus|mengulang|pengurangan nilai'), const Signal('ada konsekuensi nilai', 20, 'konsekuensi')),
    // instruksi tersirat (bahasa halus)
    (RegExp(r'coba (di)?(cek|lihat|baca|periksa|perhatikan) (lagi|kembali|ulang)|(di)?cek (lagi|kembali|ulang)|dilihat lagi'), const Signal('minta dicek ulang (halus)', 20, 'tersirat')),
    (RegExp(r'masih (kurang|belum)|kurang (tepat|sesuai|lengkap|jelas)|belum (sesuai|tepat|lengkap)|perlu (di)?(perbaiki|revisi|tambah)'), const Signal('menilai ada kekurangan', 20, 'tersirat')),
    (RegExp(r'nanti (kita )?(bahas|diskusikan|lihat)|kita bahas'), const Signal('akan dibahas bersama', 6, 'tersirat')),
    (RegExp(r'sudah (saya )?(bagikan|share|kirim|jelaskan)|silakan (di)?cek (chat|pesan) sebelumnya'), const Signal('info sudah pernah dibagikan', 8, 'tersirat')),
    // informasi saja
    (RegExp(r'\b(fyi|sekadar info|sekedar info|hanya (info|mengingatkan)|informasi saja)\b'), const Signal('hanya informasi', -8, 'info')),
    (RegExp(r'\b(libur|ditiadakan|tidak ada kelas|kosong)\b'), const Signal('pemberitahuan jadwal', 4, 'info')),
  ];

  static final List<(RegExp, String)> _actions = [
    (RegExp(r'\b(di)?(cek|periksa)\b'), 'mengecek ulang'),
    (RegExp(r'\b(revisi|perbaiki|diperbaiki|direvisi)\b'), 'merevisi'),
    (RegExp(r'\b(kumpul(kan)?|dikumpul(kan)?|submit|serahkan)\b'), 'mengumpulkan'),
    (RegExp(r'\b(kirim|dikirim|upload|unggah|diunggah)\b'), 'mengirim/mengunggah'),
    (RegExp(r'\b(kerjakan|dikerjakan|buat|dibuat|susun|disusun)\b'), 'mengerjakan'),
    (RegExp(r'\b(baca|dibaca|pelajari|dipelajari)\b'), 'membaca/mempelajari'),
    (RegExp(r'\b(siapkan|disiapkan|persiapkan|bawa|dibawa)\b'), 'menyiapkan'),
    (RegExp(r'\b(hadir|datang)\b'), 'hadir'),
    (RegExp(r'\b(isi|diisi|lengkapi|dilengkapi)\b'), 'melengkapi/mengisi'),
    (RegExp(r'\b(presentasi(kan)?|dipresentasikan)\b'), 'presentasi'),
  ];

  static UrgencyResult analyze(String message) {
    final t = message.toLowerCase();
    final signals = <Signal>[];
    final deadlines = <String>[];
    var score = 15;
    for (final (re, sig) in _rules) {
      final m = re.firstMatch(t);
      if (m == null) continue;
      signals.add(sig);
      score += sig.weight;
      if (sig.kind == 'waktu') deadlines.add(m.group(0)!.trim());
    }
    final actions = <String>[];
    for (final (re, a) in _actions) {
      if (re.hasMatch(t) && !actions.contains(a)) actions.add(a);
    }
    score += (actions.length * 6).clamp(0, 18);
    if (t.contains('?')) score += 4;

    String? hidden;
    if (signals.any((s) => s.label.startsWith('minta dicek') || s.label.startsWith('menilai ada kekurangan'))) {
      hidden = 'permintaan revisi/perbaikan';
    } else if (signals.any((s) => s.label.startsWith('info sudah pernah'))) {
      hidden = 'teguran halus untuk membaca info yang sudah dibagikan';
    }
    return UrgencyResult(
      score: score.clamp(0, 100),
      signals: signals,
      deadlines: deadlines,
      actions: actions,
      hiddenInstruction: hidden,
    );
  }
}
