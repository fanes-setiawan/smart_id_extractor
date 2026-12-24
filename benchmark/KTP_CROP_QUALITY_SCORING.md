# KTP Crop Quality Scoring Prototype (Tahap 2)

> Status: **Terisolasi di `benchmark/`**. Tidak ada perubahan pada `lib/`, `pubspec.yaml`, UI production, `KtpModel`, public API, maupun Face Photo Crop.

## File Prototype
- [benchmark/ktp_crop_quality_scorer.dart](ktp_crop_quality_scorer.dart)

## Definisi Metrik & Bobot
| Metrik | Bobot | Cara Pengukuran | Batasan |
|---|---:|---|---|
| **Aspect ratio consistency** | 25 | Jarak rasio `width / height` terhadap ID-1 (`1.5858`) | Tidak mendeteksi distorsi trapesium bila bounding box tetap proporsional |
| **OCR text retention** | 25 | Rasio token (`len >= 2`) dari OCR input asli yang masih muncul di OCR hasil crop | Bergantung pada kualitas OCR awal |
| **Cropped image resolution** | 20 | `>= 960x600` (1.0), `>= 640x400` (0.65), di bawahnya (0.25) | Resolusi tinggi tetap bisa blur |
| **Image sharpness** | 20 | `KtpBlurDetectorPrototype` (Variance of Laplacian, downsample `240px`) | Threshold masih *provisional* (menunggu kalibrasi `vivo_1901`) |
| **Card boundary completeness** | 10 | Hanya dihitung jika `fourCornerRetentionScore` dari ground truth tersedia | Ditandai `unvalidated` bila null (tidak dibuat-buat) |

Skor akhir dinormalisasi `0–100` hanya dari metrik yang terukur:
- `excellent`: `>= 80`
- `acceptable`: `60–79`
- `poor`: `< 60`
- `needsFallback = true` jika `poor`, `text_retention < 0.70`, atau deviasi rasio `> 20%`.

> **Catatan**: Skor kualitas crop **bukan** skor akurasi OCR; wajib divalidasi terpisah dengan CER/WER pada dataset KTP anonim.

**STOP — prototype scoring selesai.** Belum ada perubahan ke `lib/` maupun production.
