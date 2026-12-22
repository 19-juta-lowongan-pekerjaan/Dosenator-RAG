# Dosenator-RAG Mobile

Aplikasi Android (Flutter) dari proyek **DOSENATOR-RAG** (Kelompok 1). Model bahasa
**RWKV-V7** berjalan **langsung di HP** (self-hosted, embedded): tidak ada server, tidak ada
API cloud. Model GGUF di-*memory-map* dari penyimpanan aplikasi dan dieksekusi di CPU HP lewat
[llama.cpp](https://github.com/ggml-org/llama.cpp), yang mengimplementasikan arsitektur RWKV-7
"Goose" (operator `rwkv_wkv7`, update state *generalized delta rule* di slide 04.1).

## Fitur (sesuai PPT)

| Di PPT | Di aplikasi |
| --- | --- |
| Nggak salah tangkap maksud, estimasi risiko/urgensi (slide 00, 05) | Tab **Analisis**: tempel pesan dosen → kartu seperti slide 05: **Urgensi** (skor 0–100 + level Rendah … Tinggi dari sinyal NLP), **Makna** (1–2 kalimat dari RWKV-V7), tindakan & tenggat, dan **Bukti** berupa kutipan baris chat/materi yang paling relevan (mis. jadwal pengumpulan) |
| Tanya materi / FAQ dari modul yang di-upload, dengan sumber (slide 05) | Tab **Tanya**: chat, jawaban dijangkar ke materi lewat RAG dan menyebut sumber, mis. `Modul 2 · hlm. 3–5`; ketuk chip sumber untuk melihat potongan teksnya |
| AI Agent pencari info web (slide 00, 03.4) | Jika materi tidak cukup (kemiripan rendah, atau ada istilah pertanyaan yang tidak muncul di materi) atau tombol 🌐 aktif, agent mencari di Wikipedia Indonesia dan Inggris (termasuk terjemahan judul lewat *langlink*), memilih arti yang paling dekat dengan kosakata materi (mis. "triangulasi" → *Triangulation (social science)*, bukan geometri), lalu memasukkannya ke prompt sebagai `[W1]`. Langkah pencariannya tampil di bawah jawaban |
| Upload konteks manual & ekstrak chat history (slide 05) | Tab **Konteks**: upload PDF modul, import ekspor chat WhatsApp (.txt/.zip), atau tulis catatan |
| Data preparation: parsing, filtering, anonimisasi, normalisasi, label, chunking (slide 03.1) | `lib/nlp/wa_parser.dart`: regex format WA (Android/iOS, D/M & M/D), buang pesan sistem/media/dihapus/daftar absen berantai, nama/NIM/no. HP → `[DOSEN]`, `[KETUA_KELAS]`, `[MHS_01]`, `[NIM]`, `[NO_HP]`, normalisasi slang ("pa" → "pak"), label jenis pesan (izin/tugas/materi/pengumuman/tanya) |
| Pipeline RAG: chunk ±300–500 token + overlap ±50, embedding multibahasa, vector store, top-k cosine (slide 03.4) | `lib/rag/`: chunk 220 kata (≈350 token) + overlap 32 kata; embedding **multilingual-e5-small** (on-device juga); retrieval hybrid cosine + BM25; vector store JSON lokal |
| RWKV-V7: memori konstan O(1) vs KV-cache O(n) (slide 04.1) | Tab **Model** menampilkan ukuran state RWKV-V7 yang tetap vs KV-cache Transformer setara, info CPU, kecepatan token/detik |

## Model yang bisa dipakai

Diunduh sekali dari Hugging Face lewat tab **Model** (atau impor file `.gguf` sendiri):

| Model | Ukuran | RAM HP | Catatan |
| --- | --- | --- | --- |
| RWKV-V7 G1d 0.1B Q8_0 | 212 MB | ≥ 2 GB | uji coba, jawaban sederhana |
| RWKV-V7 G1d 0.4B Q8_0 | 501 MB | ≥ 4 GB | cepat, cukup untuk FAQ singkat |
| **RWKV-V7 G1n 1.5B Q4_K_M** | 1,02 GB | ≥ 6 GB | **disarankan** |
| RWKV-V7 G1n 2.9B Q4_K_M | 1,92 GB | ≥ 8 GB | kualitas terbaik, lebih lambat |
| multilingual-e5-small Q8_0 | 132 MB | — | embedding untuk RAG (opsional; tanpa ini pencarian memakai BM25) |

Format prompt dipilih otomatis: `User: …\n\nAssistant:` untuk G1d, format NAS `User✿…✿\nBot✿` untuk G1n.
Mode berpikir (`<think>`) dimatikan agar cepat di HP.

## Arsitektur

```
Flutter UI (lib/ui)  ──>  Assistant (lib/services/assistant.dart)
                            │  1. retrieval top-k  ── KnowledgeBase (JSON + vektor e5)
                            │  2. web agent        ── Wikipedia API (opsional)
                            │  3. prompt RWKV       ── lib/engine/prompt_format.dart
                            ▼
                     NativeEngine (isolate)  ── dart:ffi ──  libdosenator_llm.so
                                                              (native/dosenator_llm.cpp)
                                                                     │
                                                                 llama.cpp / ggml
                                                     (CPU varian armv8.0 … armv9.2 dipilih saat runtime)
```

- `native/dosenator_llm.{h,cpp}`: API C kecil di atas llama.cpp (load, prefill, token per token,
  batal, embedding).
- `lib/engine/native_engine.dart`: menjalankan engine di *isolate* terpisah supaya UI tidak macet;
  token di-stream ke UI, UTF-8 yang terpotong antar-token dirapikan, *stop string* tidak pernah tampil.
- Dua engine dimuat bersamaan: model chat RWKV-V7 dan model embedding e5.
- Teks PDF diekstrak di HP dengan PDFBox-Android (`android/app/src/main/kotlin/.../MainActivity.kt`,
  channel `dosenator/pdf`). Tidak memakai plugin PDF berbasis PDFium karena plugin itu membuat
  *symlink* saat build dan gagal di Windows tanpa Developer Mode.

## Build

Prasyarat: Flutter 3.38+, Android SDK, NDK 27 (bawaan Flutter), CMake 3.22.1 dari SDK Manager.

```powershell
cd app\dosenator_mobile
.\native\fetch_llama.ps1          # hanya kalau folder native\llama.cpp belum ada
flutter pub get
flutter build apk --release --target-platform android-arm64,android-x64
```

APK ada di `build\app\outputs\flutter-apk\app-release.apk`. Build pertama lama (llama.cpp
dikompilasi untuk 7 varian CPU ARM, dipilih otomatis sesuai HP). ABI `x86_64` hanya untuk emulator
Android di PC dan dibangun untuk CPU dengan AVX2 (Intel Haswell / AMD Zen ke atas).

Install ke HP: `adb install -r build\app\outputs\flutter-apk\app-release.apk`, atau salin APK ke HP.

### Kunci rilis dan distribusi

APK siap bagi ada di folder utama proyek di PC pembuat: `output\Dosenator-v1.0.0.apk` (Android 7.0+,
64-bit). APK, kunci rilis, slide, dan dataset tidak ikut di repositori ini.

- Build rilis ditandatangani dengan `android\dosenator-release.jks`; kata sandinya di
  `android\key.properties`. **Cadangkan kedua file ini dan jangan dibagikan.** Kalau hilang, versi
  baru tidak bisa dipasang menimpa versi lama. Tanpa kedua file itu, build memakai kunci debug.
- Sebelum membagikan versi baru, naikkan `version:` di `pubspec.yaml` (mis. `1.0.1+2`).
- Versi yang dipasang sebelum 22 Des 2026 memakai kunci debug, jadi harus dihapus dulu dari HP
  (model dan konteks di dalam aplikasi ikut terhapus).

### Ikon

Ikon digambar oleh `tool\icon\make_icon.py`: gelembung chat dosen sebagai wajah robot bertoga, dengan
warna deck. Skrip ini menulis ikon adaptif (Android 8+), versi satu warna untuk ikon bertema
(Android 13+), PNG untuk Android 7, dan gambar utama `tool\icon\dosenator_icon_512.png`.

## Cara pakai

1. Buka tab **Model** → unduh **RWKV-V7 G1n 1.5B** (atau 0.4B untuk HP RAM 4 GB) dan
   **multilingual-e5-small**. Model langsung dimuat; status di pojok kanan atas jadi hijau.
2. Tab **Konteks** → upload PDF modul dan/atau ekspor chat grup WhatsApp
   (WhatsApp → grup → ⋮ → Lainnya → Ekspor chat → Tanpa media → simpan ke Files). Saat import,
   tandai siapa dosen dan ketua kelas; nama asli tidak disimpan.
3. Tab **Tanya** untuk FAQ materi, tab **Analisis** untuk membaca pesan dosen.

Setelah model diunduh, aplikasi bekerja **offline** (kecuali AI Agent web).

## Pengujian

```powershell
flutter test                                  # 26 unit test: parser WA, anonimisasi, urgensi, chunking, BM25, stream, prompt, bukti, AI Agent (HTTP tiruan)
dart run tool/engine_smoke.dart <dosenator_llm.dll|.so> <model.gguf> [e5.gguf] [classic|nas]
```

`engine_smoke` memuat engine native tanpa UI: generate, kecepatan, pembatalan, dan embedding.

### Hasil uji di HP sungguhan

POCO M7 Pro 5G (MediaTek Dimensity 7025: 2× Cortex-A78 + 6× A55, RAM 8 GB, Android 16 / HyperOS 3),
model G1n 1.5B Q4_K_M + e5, 4 thread:

| Alur | Hasil |
|---|---|
| Impor model 1.02 GB dari penyimpanan, unduh e5 (132 MB, ±10 MB/dtk) | lancar, keduanya **Aktif** |
| Upload PDF (PDFBox), impor chat WA (peran otomatis, NIM → `[NIM]`), catatan | 3 dokumen, 4 potongan ber-embedding |
| Analisis pesan slide 05 | Urgensi Sedang–Tinggi 65/100, makna + 3 bukti, ±20 dtk |
| FAQ "Paradigma penelitian itu apa sih?" | jawaban dari Modul 2 · hlm. 1–3, ±40 dtk |
| FAQ "Apa itu triangulasi data?" (tidak ada di materi) | AI Agent → Wikipedia *Triangulation (social science)*, ±27 dtk |
| Kecepatan | prefill ±25 token/dtk, generasi ±7 token/dtk; state RWKV 13 MB vs KV-cache setara 805 MB |

Catatan HyperOS: sebagian thread aplikasi dikunci ke 2 inti besar. Engine melepas kunci itu sebelum
inferensi (`sched_setaffinity`), kalau tidak 6–8 thread berebut 2 inti dan generasi turun ke 0,1 token/dtk.
Untuk memasang/menguji lewat adb di HP Xiaomi, aktifkan **Instal via USB** dan **Debug USB (Setelan keamanan)**.

## Privasi

- Inferensi model dan embedding 100% di HP.
- Chat WhatsApp dianonimkan sebelum disimpan (lihat potongan hasilnya di Konteks → ketuk dokumen).
- Yang keluar dari HP hanya: unduhan model dari Hugging Face, dan kata kunci pertanyaan ke
  Wikipedia bila AI Agent aktif (bisa dimatikan di tab Model).

## Batasan

- Model kecil (0.1B/0.4B) sering kurang patuh instruksi; pakai 1.5B untuk demo.
- Wikipedia membatasi permintaan (HTTP 429) bila terlalu sering; agent lalu menjawab dari materi saja dan
  menuliskan "Wikipedia sedang membatasi permintaan" di jejak pencariannya.
- PDF hasil scan / terkunci kata sandi tidak bisa diekstrak; salin isinya lewat "Tulis Catatan".
  Upload PDF hanya di Android.
- Target Android. Folder `windows/` ikut membangun engine untuk uji di desktop, tetapi
  Flutter di Windows mewajibkan **Developer Mode** untuk proyek yang memakai plugin. iOS belum dikonfigurasi.
