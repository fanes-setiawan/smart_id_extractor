# Laporan Prototype — Crop Quality Improvement (KTP Only)

> Status: **Terisolasi di `benchmark/`**. Tidak ada perubahan pada `lib/`, `pubspec.yaml`, UI, `KtpModel`, public API, face crop production, maupun dokumen selain KTP.

## File Prototype
- [benchmark/ktp_crop_prototypes.dart](ktp_crop_prototypes.dart)
  - **`FacePhotoCropPrototype.cropWithPaddingAndGuard`**
    - Menggunakan deteksi klaster warna merah/biru tua yang sama dengan `cropKtpPhoto`.
    - Menambahkan **padding proporsional 5%** (dalam rentang 4–6%).
    - Menambahkan **aspect-ratio guard `0.65–0.85`** dengan memperluas sisi yang lebih pendek secara simetris (**tanpa stretching**).
    - Fallback ke kotak matematis `3:4` lama jika deteksi warna lemah.
  - **`KtpDocumentCropPrototype.cropWithBlurAndBoundaryGuard`**
    - Menjalankan **blur gate** (`KtpBlurDetectorPrototype`, downsample `240px`, Variance of Laplacian).
    - Mencoba **4-point perspective warp** lewat `DocumentCropper.cropDocumentWithRecognizedText` dengan shared `recognizeFile`.
    - **Boundary validation**: rasio aspek `1.5858 ± 15%` dan retensi token teks tepi `>= 85%`.
    - Fallback aman ke `KtpExtractor.cropImageForKtp` jika warp/validasi gagal.

## Status Pengujian & Perbandingan
| Metrik | Baseline (`lib/`) | Kandidat Prototype | Status |
|---|---|---|---|
| Face retention / clipping | Perlu dataset KTP anonim | Perlu dataset KTP anonim | Menunggu gambar uji |
| Card boundary / text retention / OCR readability | Perlu dataset KTP anonim | Perlu dataset KTP anonim | Menunggu gambar uji |
| Waktu proses & Peak RAM (`VmHWM`) | `vivo_1901` | `vivo_1901` | Menunggu pengujian device |

> Tidak ada angka akurasi atau benchmark fiktif yang dilaporkan.

**STOP — prototype dan laporan selesai.** Belum ada integrasi ke production. Menunggu review hasil uji gambar pembanding sebelum menyentuh `lib/`.
