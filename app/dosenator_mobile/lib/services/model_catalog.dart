// RWKV-V7 models (GGUF) the app can download and run on the phone, plus
// the embedding model of the RAG retriever.
import '../engine/prompt_format.dart';

class CatalogModel {
  const CatalogModel({
    required this.id,
    required this.title,
    required this.badge,
    required this.note,
    required this.repo,
    required this.file,
    required this.sizeBytes,
    required this.minRamGb,
    this.style = PromptStyle.classic,
    this.embedding = false,
  });

  final String id;
  final String title;
  final String badge;
  final String note;
  final String repo;
  final String file;
  final int sizeBytes;
  final int minRamGb;
  final PromptStyle style;
  final bool embedding;

  String get url => 'https://huggingface.co/$repo/resolve/main/$file';
  String get sizeLabel => formatBytes(sizeBytes);
}

const List<CatalogModel> rwkvModels = [
  CatalogModel(
    id: 'g1d-0.1b',
    title: 'RWKV-V7 G1d 0.1B',
    badge: 'Paling ringan',
    note: 'Untuk uji coba di HP spek rendah. Jawaban masih sederhana.',
    repo: 'shoumenchougou/RWKV7-G1d-0.1B-GGUF',
    file: 'rwkv7-g1d-0.1b-Q8_0.gguf',
    sizeBytes: 212372928,
    minRamGb: 2,
  ),
  CatalogModel(
    id: 'g1d-0.4b',
    title: 'RWKV-V7 G1d 0.4B',
    badge: 'Seimbang',
    note: 'Cepat di HP RAM 4 GB. Cukup untuk FAQ materi singkat.',
    repo: 'shoumenchougou/RWKV7-G1d-0.4B-GGUF',
    file: 'rwkv7-g1d-0.4b-Q8_0.gguf',
    sizeBytes: 501498016,
    minRamGb: 4,
  ),
  CatalogModel(
    id: 'g1n-1.5b',
    title: 'RWKV-V7 G1n 1.5B',
    badge: 'Disarankan',
    note: 'Jawaban jauh lebih baik & paham konteks. HP RAM 6 GB ke atas.',
    repo: 'shoumenchougou/RWKV7-G1n-1.5B-GGUF',
    file: 'rwkv7-g1n-1.5b-Q4_K_M.gguf',
    sizeBytes: 1024660000,
    minRamGb: 6,
    style: PromptStyle.nas,
  ),
  CatalogModel(
    id: 'g1n-2.9b',
    title: 'RWKV-V7 G1n 2.9B',
    badge: 'Kualitas terbaik',
    note: 'Paling pintar, tapi lebih lambat. HP RAM 8 GB ke atas.',
    repo: 'shoumenchougou/RWKV7-G1n-2.9B-GGUF',
    file: 'rwkv7-g1n-2.9b-Q4_K_M.gguf',
    sizeBytes: 1919052096,
    minRamGb: 8,
    style: PromptStyle.nas,
  ),
];

const CatalogModel embeddingModel = CatalogModel(
  id: 'e5-small',
  title: 'multilingual-e5-small',
  badge: 'Embedding RAG',
  note: 'Mengubah potongan materi & pertanyaan jadi vektor makna (384 dimensi, multibahasa).',
  repo: 'TwinSunsLLC/multilingual-e5-small-gguf',
  file: 'multilingual-e5-small-q8_0.gguf',
  sizeBytes: 132439008,
  minRamGb: 2,
  embedding: true,
);

String formatBytes(num b) {
  if (b >= 1e9) return '${(b / 1e9).toStringAsFixed(2)} GB';
  if (b >= 1e6) return '${(b / 1e6).toStringAsFixed(0)} MB';
  if (b >= 1e3) return '${(b / 1e3).toStringAsFixed(0)} KB';
  return '$b B';
}
