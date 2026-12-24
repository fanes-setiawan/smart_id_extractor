# Laporan Kalibrasi KTP Blur Detector — Vivo 1901

> Status: **Menunggu 15–20 foto KTP sintetis/anonim untuk pengujian aktual di `vivo_1901`**. Belum ada angka hasil pengujian yang diisi (tidak ada angka fiktif).

## Metadata Perangkat Target
- **Model**: `vivo_1901` (serial `U4XS8DCMVWHAFQYH`)
- **Total RAM**: ~4 GB (`MemTotal: 3900672 kB`)
- **Algoritma**: Variance of Laplacian (kernel 3×3, downsample lebar `240px`)
- **File prototype**: [ktp_blur_detector_prototype.dart](ktp_blur_detector_prototype.dart)
- **Threshold awal (provisional)**: `blurry < 100.0`, `slightlyBlurry: 100.0–299.9`, `sharp >= 300.0`

## Target Komposisi Dataset (Minimal 15–20 Foto Anonim/Sintetis)
| Kondisi Visual Sebenarnya | Jumlah Target |
|---|---:|
| Tajam / fokus | 5 |
| Sedikit blur | 5 |
| Sangat blur | 5 |
| Miring tetapi fokus | 3 |
| Pencahayaan kurang | 2 |

## Tabel Pengukuran Per Foto
| sample_id | Kondisi Visual | `laplacian_variance` | Kategori Terdeteksi | `elapsed_ms` | `sampled_resolution` | `rss_after_mb` | `vmhwm_peak_mb` |
|---|---|---:|---|---:|---|---:|---:|
| *(belum diisi)* | | | | | | | |

## Confusion Matrix Klasifikasi
| Aktual \ Prediksi | `sharp` | `slightlyBlurry` | `blurry` |
|---|---:|---:|---:|
| **Tajam** | - | - | - |
| **Sedikit blur** | - | - | - |
| **Sangat blur** | - | - | - |

## Ringkasan Evaluasi
- **Distribusi variance**: *(menunggu data)*
- **Threshold terbaik hasil kalibrasi**: *(menunggu data)*
- **Latency rata-rata & p95**: *(menunggu data)*
- **Peak RAM (`VmHWM`)**: *(menunggu data)*
- **Kasus tepi yang wajib dicek**: KTP miring tapi fokus, pencahayaan kurang, tekstur berbeda, tulisan kecil.
- **Status production**: `lib/`, `pubspec.yaml`, face crop, dan OCR pipeline **tidak diubah**.
