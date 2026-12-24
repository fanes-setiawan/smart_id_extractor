# Research & Prototype Report: Local Tiny OCR Correction Model (KTP Only)

> Status: **Terisolasi di `experiments/tiny_ocr_corrector/`**. Tidak ada file produksi (`lib/`, `pubspec.yaml`, Android/iOS config, UI, public API, maupun KK/SIM/Surat Sehat/Passport) yang diubah.

## A–C. Candidate Model Comparison, Actual Size & License

| Model | Ukuran / Parameter | Lisensi | Batas `< 100 MB` |
|---|---|---|---|
| **Qwen2.5-0.5B-Instruct** (`Q4_K_M`) | ~380–400 MB (GGUF) | Apache 2.0 (experimental baseline saja) | **Tidak** — hanya untuk dev machine |
| **Horizon-10M-Corrector** (`Nebulixlabs/Horizon-10M-Corrector`) | 12.7M params (FP32 ~50 MB, FP16 ~25 MB, INT8 ~13 MB est.) | Cek langsung di model card HF (`Nebulixlabs/Horizon-10M-Corrector`) sebelum distribusi | Ya (setelah kuantisasi) |
| **OCR Cleaner v1** (`Cyronius/ocr-cleaner-v1`) | ~650 KB | MIT (`LICENSE-MIT`) | Ya |
| **Custom Tiny OCR Corrector** | Target **2–20 MB** (INT8) | Milik project sendiri | Ya |

## D. Indonesian Language Suitability
- **Qwen2.5-0.5B**: multilingual baik, tetapi terlalu besar (>100 MB) dan berisiko OOM di Android RAM 2 GB.
- **Horizon-10M-Corrector**: perlu verifikasi tokenizer & dataset pada domain nama/alamat Indonesia agar tidak mengoreksi proper noun secara keliru.
- **OCR Cleaner v1**: sangat ringan (~650 KB), namun berfokus pada karakter English/ASCII umum; belum teruji untuk pola field KTP Indonesia (`KELURAHAN`, `KECAMATAN`, nama lokal).
- **Custom Tiny Model**: paling sesuai untuk KTP Indonesia karena bisa dilatih khusus pada pola field KTP dan **tanpa** menyentuh `nik`.

## E. Custom Model Architecture Recommendation
- **Rekomendasi utama**: **Character-level / Byte-level Encoder-Decoder atau Seq2Seq Tiny Transformer / BiGRU + Copy Mechanism** (target 2–20 MB INT8).
- Prioritaskan *character-level edit/correction* (bukan generative text completion) agar:
  - Proper noun tidak dikarang.
  - Field kosong tidak diisi paksa.
  - Output mudah divalidasi secara deterministik oleh Dart (mis. batas edit distance).

## F. Dataset Specification
Diimplementasikan di [synthetic_corruption_generator.py](synthetic_corruption_generator.py) dengan schema JSONL:
- `sample_id`, `field_type`, `corruption_type`, `original_ocr`, `ground_truth`.
- Field target: 15 field (`name`, `placeBirth`, `birthDay`, `gender`, `address`, `rt`, `rw`, `province`, `city`, `district`, `subDistrict`, `religion`, `marital`, `occupation`, `nationality`).
- **`nik` secara eksplisit dikecualikan.**
- Split wajib berbasis *sample/card ID* (bukan baris) agar tidak ada data leakage antara train / validation / test.

## G. Training Strategy
1. Mulai dari dataset sintetis anonim + (bila tersedia & berizin) pasangan OCR nyata yang dianonimkan.
2. Evaluasi *byte-level* vs *character-level* dengan **loss yang memberi penalti tinggi pada false correction** (khususnya `name` dan field identitas).
3. Kuantisasi `INT8` lalu konversi ke **LiteRT/TFLite** atau **ONNX Runtime Mobile**.

## H. Mobile Runtime Comparison

| Runtime | Estimasi Overhead Native Binary | Android / iOS | Catatan |
|---|---|---|---|
| **LiteRT / TFLite** | Rendah–sedang (~2–8 MB per ABI) | Android & iOS didukung | Selaras dengan dependency TFLite yang sudah ada di project |
| **ONNX Runtime Mobile** | Sedang (~5–15 MB per ABI) | Android & iOS didukung | Fleksibel untuk arsitektur Transformer kecil |
| **llama.cpp** | Besar (~15–40 MB + model 380–400 MB) | Android & iOS didukung | Hanya untuk eksperimen Qwen baseline |

Total tambahan ukuran aplikasi untuk **Custom Tiny Model + LiteRT/TFLite** diproyeksikan jauh di bawah batas **100 MB**.

## I–J. Android RAM 2 GB & iOS Feasibility
- **Android RAM 2 GB**: layak untuk Custom Tiny Model (2–20 MB INT8) dengan eksekusi *sequential* (setelah ML Kit selesai), tetap opsional & bisa di-bypass.
- **iOS (iPhone 13+)**: sangat layak untuk LiteRT/TFLite maupun ONNX Runtime Mobile (dengan CoreML opsional).

## K. Accuracy Benchmark Status
Perbandingan kuantitatif (1–6: ML Kit existing, rule-based, Horizon-10M, OCR Cleaner v1, Custom Tiny Model, Qwen baseline) **belum dijalankan** karena model weight belum diunduh/dilatih dan dataset KTP berlabel ground truth belum tersedia. **Tidak ada klaim peningkatan akurasi tanpa hasil pengujian aktual.**

## L. Final Recommendation
1. Lanjutkan **benchmark preprocessing existing** (Tahap 2) terlebih dahulu setelah dataset KTP anonim tersedia.
2. Jika masih ada error karakter yang tidak tertangani rule-based, **latih Custom Tiny Character-Level Corrector (target 2–20 MB INT8)** menggunakan LiteRT/TFLite.
3. Pertahankan **`nik` di luar koreksi model AI** dan selalu validasi kandidat secara deterministik di Dart.
4. Simpan **Qwen2.5-0.5B** hanya sebagai *experimental baseline* di development machine.
