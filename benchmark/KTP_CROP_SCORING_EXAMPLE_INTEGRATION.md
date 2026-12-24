# Laporan Integrasi KTP Crop Quality Scoring ke Example (Tahap 3)

> Status: **Terisolasi di `example/` dan `benchmark/`**. Tidak ada perubahan pada `lib/`, `pubspec.yaml`, `KtpModel`, public API, UI production, maupun Face Photo Crop.

## Perubahan yang Dilakukan
- [example/lib/crop_comparison_screen.dart](file:///d:/Fanes/smart_id_extractor/example/lib/crop_comparison_screen.dart)
  - Menjalankan `KtpCropQualityScorer.score` untuk **KTP Document Crop lama** dan **kandidat** menggunakan `precomputedOriginalOcr` yang sama dari `recognizeFile(input)`.
  - Menampilkan pada masing-masing kartu hasil:
    - `totalScore/100` dan `status` (`excellent` / `acceptable` / `poor`)
    - Indikator `PERLU FALLBACK` bila `needsFallback == true`
    - Rincian metrik: `aspect_ratio`, `text_retention`, `laplacian_variance` (VoL), dan `boundary_completeness` (ditandai `unvalidated` bila null)
    - Alasan (`reasons`) dan catatan fallback (`note`)
  - **Face Photo Crop** tidak diubah dan tidak diberi scorer dokumen.

## Catatan Penting
- Skor kualitas crop **bukan** skor akurasi OCR (CER/WER tetap harus diukur terpisah dengan ground truth).
- Bobot dan threshold VoL masih bersifat *provisional* hingga dikalibrasi dengan dataset KTP anonim.

**STOP — integrasi ke halaman eksperimen `example` selesai.** Belum ada integrasi ke production `lib/`.
