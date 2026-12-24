# KTP Preprocessing Benchmark Harness (Terisolasi)

Folder ini berada **di luar `lib/`** sehingga tidak mengubah pipeline produksi, `KtpModel`, UI, public API, maupun alur KK/SIM/Surat Sehat/Passport.

## Struktur File
```text
benchmark/
├── README.md
├── ktp_preprocessing_benchmark.dart
└── dataset/
    ├── ground_truth.sample.json   # template (tanpa data asli)
    ├── ground_truth.json          # lokal Anda (jangan di-commit)
    └── images/                    # 20–50 foto KTP anonim (jangan di-commit)
```

## Kandidat Benchmark
| Kandidat | Deskripsi |
|---|---|
| `baseline` | `KtpExtractor.cropImageForKtp` existing |
| `candidateAGlareDiag` | Baseline + deteksi silau/glare diagnostik (downsampled width `240px`) |
| `candidateBPerspective` | `DocumentCropper.cropDocumentWithRecognizedText` (4-point warp) memakai `recognizeFile` bersama |
| `candidateCPerspectiveMildContrast` | Kandidat B + `adjustColor(contrast: 1.12)` (tanpa hard threshold) |
| `candidateDPerspectiveMildSharpen` | Kandidat B + konvolusi sharpen ringan `3x3` (eksperimen terpisah) |

## Peningkatan Pengukuran (v2)
1. **Peak Memory Monitoring (`MemorySnapshot`)**:
   - Di Android/Linux membaca `/proc/self/status` (`VmRSS` sebelum/sesudah dan `VmHWM` sebagai peak RSS).
   - **Keterbatasan**: pemisahan *Java heap* vs *native memory* membutuhkan channel native Android (`Debug.MemoryInfo`), tidak tersedia di Dart murni. Di iOS `/proc` tidak tersedia sehingga field memory bernilai `null`.
2. **Perspective Correction Quality (`PerspectiveQualityMetrics`)**:
   - Mengevaluasi rasio aspek hasil warp terhadap standar ID-1 (`1.5858 ± 15%`), retensi token teks tepi (`edge_text_retention_ratio`), dan flag potensi terpotong (`possible_edge_clipping`).
   - Jika ground truth sudut kartu tidak tersedia, `four_corner_gt_validated` dan `corner_order_valid` ditandai `null` (belum tervalidasi) — **tidak ada estimasi fiktif**.
3. **Normalisasi CER/WER (`normalizeFieldValue`)**:
   - Case-insensitive, normalisasi whitespace, normalisasi tanda baca ringan (`[,;:]+`), dan normalisasi separator tanggal (`DD/MM/YYYY` → `DD-MM-YYYY`).
   - **NIK tidak dinormalisasi karakter miripnya** (`O` vs `0`, `I` vs `1` tetap terhitung error).
4. **Device Metadata (`DeviceMetadata`)**:
   - Mencatat OS, OS version, model perangkat (opsional via `deviceModelOverride`), `MemTotal`, `MemAvailable` sebelum benchmark, resolusi gambar, ukuran file, serta durasi `preprocess_ms`, `ocr_ms`, dan `parse_ms`.

## Cara Menjalankan di Android / iOS Nyata
1. Siapkan 20–50 foto KTP yang sudah dianonimkan (termasuk NIK, nama, alamat) di `benchmark/dataset/images/` dan salin `ground_truth.sample.json` menjadi `ground_truth.json`.
2. Panggil `KtpPreprocessingBenchmark.runDataset(...)` dari integration test pada perangkat nyata:
   - **Android** (`vivo_1901` RAM 4 GB tersedia sebagai baseline menengah; tetap wajib uji di RAM 2 GB sebelum rilis minimum): `fvm flutter test integration_test/... -d U4XS8DCMVWHAFQYH`
   - **iOS** (iPhone 13+): `fvm flutter test integration_test/... -d <ios_device_id>`
3. Output JSON hanya berisi `sample_id`, kondisi, metadata perangkat, dan metrik agregat (**tanpa** NIK atau identitas asli).

## Status Hasil
Dataset berlabel ground truth belum tersedia, sehingga **tidak ada angka benchmark fiktif** yang dilaporkan.

---

## KTP OCR Dataset Evaluation Harness (Akurasi, CER, & Safety Readiness)

Untuk evaluasi akurasi 30–50 foto KTP anonim tanpa mengubah OCR engine maupun parser:
- Template ground truth (17 field): `benchmark/dataset/ktp_evaluation_ground_truth.sample.json`
- Runner & metrik evaluasi: `benchmark/ktp_dataset_evaluator.dart` (`KtpDatasetEvaluator`)
- Output ekspor: JSON (`ktp_evaluation_report.json`), ringkasan CSV (`ktp_evaluation_summary.csv`), dan metrik per sampel CSV (`ktp_evaluation_samples.csv`) tanpa menyertakan PII/teks mentah KTP.

### Cara Menjalankan
1. Salin `benchmark/dataset/ktp_evaluation_ground_truth.sample.json` menjadi `benchmark/dataset/ktp_evaluation_ground_truth.json` (sudah di-ignore di `.gitignore`) dan letakkan foto anonim pada `benchmark/dataset/images/`.
2. Jalankan harness unit test terisolasi dengan `flutter test test/ktp_dataset_evaluator_test.dart`.
3. Untuk eksekusi ML Kit/VisionKit aktual pada perangkat nyata, panggil `KtpDatasetEvaluator.runFromManifest(File('<path>/ktp_evaluation_ground_truth.json'), outputDir: Directory('<path>/reports'))` dari integration runner pada Android (`flutter test ... -d <device_serial>`) atau iOS.
