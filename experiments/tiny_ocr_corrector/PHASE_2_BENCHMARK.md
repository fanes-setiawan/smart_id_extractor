# Tahap 2 — Dataset & Benchmark Local Tiny OCR Corrector (KTP Only)

> Status: **Terisolasi di `experiments/tiny_ocr_corrector/`**. Tidak ada perubahan pada `lib/`, `pubspec.yaml`, konfigurasi Android/iOS, UI, `KtpModel`, public API, maupun dokumen selain KTP.

## 1. Hasil Audit `synthetic_corruption_generator.py`
- **Pengecualian `nik`**: `nik` tidak ada di `ALLOWED_FIELDS` dan memiliki `assert field_type != "nik"`. Tidak pernah masuk ke data training maupun inferensi.
- **Integritas `ground_truth`**: string `ground_truth` tidak dimutasi; fungsi korupsi hanya mengembalikan tuple `(corrupted_text, corruption_type)`.
- **Distribusi korupsi**: saat ini `per_seed=3` hanya mengambil 3 fungsi pertama (`confusion`, `missing`, `inserted`) dari 5 fungsi yang ada (`whitespace` dan `transposition` belum ikut terambil jika `per_seed=3`).
  - **Rekomendasi**: gunakan `per_seed=5` atau pemilihan berbobot acak agar distribusi mencakup `merged_words`, `split_word`, `extra_whitespace`, dan `transposition` secara seimbang.
- **Unit test generator**: ditambahkan di [test_generator.py](test_generator.py).

## 2. Struktur Dataset & Pembagian Berbasis Dokumen
Target pembagian **berdasarkan `doc_id` (bukan acak baris)** untuk mencegah data leakage:
- `train` (70% dokumen)
- `val` (15% dokumen)
- `test` (15% dokumen)

Saat ini tersedia **48 sampel sintetis anonim** di [sample_dataset.jsonl](sample_dataset.jsonl) untuk pengujian format. Dataset OCR KTP nyata yang sudah dianonimkan belum tersedia; tidak ada NIK, nama, atau alamat asli yang disimpan.

## 3. Status Benchmark 6 Kandidat

| # | Kandidat | Ukuran Artefak Aktual / Terverifikasi | Status Benchmark | Keterbatasan Utama |
|---|---|---|---|---|
| 1 | **ML Kit OCR tanpa koreksi** | Built-in (`google_mlkit_text_recognition`) | Menunggu dataset KTP nyata | Tidak mengoreksi error karakter pasca-OCR |
| 2 | **ML Kit + aturan deterministik Dart** | 0 MB tambahan | Baseline aktif (`lib/ktp_extractor.dart`) | Terbatas pada kamus & similarity field enum |
| 3 | **ML Kit + OCR Cleaner v1** (`Cyronius/ocr-cleaner-v1`) | ~650 KB (MIT License) | Belum diukur (weight belum diunduh) | Fokus English/ASCII; berisiko mengubah proper noun Indonesia |
| 4 | **ML Kit + Horizon-10M-Corrector** (`Nebulixlabs/Horizon-10M-Corrector`) | 12.7M params (FP32 ~50 MB, est. INT8 ~13 MB) | Belum diukur (weight belum diunduh; lisensi perlu cek model card HF) | Belum teruji pada nama/alamat KTP Indonesia |
| 5 | **ML Kit + Custom Tiny Corrector** | Target 2–20 MB (INT8 LiteRT/TFLite) | Belum dilatih (menunggu dataset) | Membutuhkan pasangan data sintetis + OCR nyata yang dianonimkan |
| 6 | **Qwen2.5-0.5B-Instruct** (`Q4_K_M`) | ~380–400 MB (GGUF) | Referensi dev machine saja | **Melewati batas 100 MB**; dilarang masuk production assets |

> **Catatan Kejujuran Pengukuran**: Karena dataset KTP berlabel ground truth dan model weight kandidat belum tersedia di environment ini, **tidak ada angka CER, WER, Exact Match, False Correction Rate, latency, atau peak RSS fiktif** yang dilaporkan.

## 4. Rekomendasi Kandidat yang Layak Diteruskan
1. **Prioritas utama**: selesaikan benchmark preprocessing & baseline deterministik (ML Kit + rule-based Dart) terlebih dahulu pada dataset KTP anonim.
2. **Kandidat AI paling layak (`< 100 MB`)**: **Custom Tiny Character-Level Corrector (2–20 MB INT8)** di **LiteRT/TFLite** untuk 15 field non-NIK, dengan validasi deterministik di Dart.
3. **Kandidat pembanding ringan**: `Cyronius/ocr-cleaner-v1` (~650 KB, MIT) layak diuji sebagai baseline cepat *asal* diukur ketat *false correction rate*-nya pada nama Indonesia.
4. **Dikeluarkan dari bundel produksi**: `Qwen2.5-0.5B-Instruct` (~380–400 MB) hanya untuk referensi eksperimen di development machine.
