# Laporan Audit & Rencana Perbaikan Crop Quality (KTP Only)

> Status: **Audit & dokumentasi terisolasi di `benchmark/`**. Tidak ada kode produksi (`lib/`, `pubspec.yaml`, UI, `KtpModel`, response format, public API, maupun alur KK/SIM/Surat Sehat/Passport/`SmartFaceCameraScreen`/`SmartDocumentCameraScreen`) yang diubah.

---

## 1. Audit Implementasi Face Photo Crop Saat Ini
**Lokasi**: `cropKtpPhoto` di [lib/utils/utils.dart](file:///d:/Fanes/smart_id_extractor/lib/utils/utils.dart#L999-L1095) (dipanggil oleh `KtpExtractor.cropKtpPhotoFile` di [lib/ktp_extractor.dart](file:///d:/Fanes/smart_id_extractor/lib/ktp_extractor.dart#L415-L417)).

- Decode penuh (`img.decodeImageFile`) + `img.bakeOrientation`.
- Jendela pencarian di sisi kanan kartu: `X: 64%–96%`, `Y: 22%–82%` dengan stride `3px`.
- Deteksi klaster piksel latar **merah** (`r > 130 && r > g * 1.6 && r > b * 1.6`) atau **biru tua** (`b > 130 && b > r * 1.5 && b > g * 1.3`).
- Jika `coloredPixels > 40 && detectedW >= width * 0.14 && detectedH >= height * 0.25`, langsung crop ke `[foundMinX, foundMinY, detectedW, detectedH]` **tanpa padding** dan **tanpa penjagaan rasio**.
- Fallback matematis tetap: `x = 0.70*W`, `y = 0.30*H`, `w = 0.21*W`, `h = 0.42*H` (rasio ~3:4).
- Output JPEG quality `95`.

### Akar Masalah Face Photo Crop
1. **Tidak ada padding aman** di sekitar bounding box klaster warna → berisiko memotong tipis bagian tepi kepala, dagu, atau samping wajah.
2. **Threshold warna RGB absolut** sensitif terhadap pencahayaan redup/silau dan warna biru permukaan kartu (bisa meluaskan kotak atau menghasilkan crop tidak konsisten).
3. **Bergantung pada hasil document crop yang lurus**: jika kartu masih miring/perspektif, jendela pencarian `64%–96%` bisa meleset.
4. **Tidak ada penjagaan rasio (aspect-ratio guard)** pada hasil deteksi warna → crop bisa terlalu lebar/sempit.

---

## 2. Audit Implementasi KTP Document Crop Saat Ini
**Lokasi**:
- `KtpExtractor.cropImageForKtp` di [lib/ktp_extractor.dart](file:///d:/Fanes/smart_id_extractor/lib/ktp_extractor.dart#L87-L408)
- `DocumentCropper` di [lib/utils/document_cropper.dart](file:///d:/Fanes/smart_id_extractor/lib/utils/document_cropper.dart#L36-L108)

- Deteksi batas kartu berbasis `cornerPoints` teks ML Kit (`marginV = nikHeight * 2.0`, `marginURight = nikHeight * 12.0`, `cardHeight = textHeight * 1.186`, rasio ID-1 `1.5858`).
- Hanya melakukan **deskew 2D planar** (`cropAndDeskewImage`), **bukan** 4-point perspective warp.
- `DocumentCropper` sudah punya 4-point perspective warp (`_cropDeskewAndEnhanceImage`) dan refinement 4 sudut (`_refineSimPerspectiveQuad`), namun refinement tersebut saat ini **hanya aktif untuk `SmartDocumentType.sim`**.
- Fallback ke TFLite `object_labeler.tflite` hanya menerima label `"Driver's license"` dan membuat ulang `ObjectDetector` tiap panggilan.

### Akar Masalah KTP Document Crop
1. **KTP terpotong di kanan/bawah**: batas kartu dihitung dari heuristik teks, bukan tepi fisik kartu — saat baris bawah tidak terbaca atau foto terlalu dekat, area crop ikut terpotong.
2. **KTP masih miring / trapesium**: deskew 2D tidak bisa mengoreksi distorsi perspektif.
3. **KTP blur tetap diproses OCR**: belum ada blur gate sebelum OCR dijalankan.

---

## 3. Kandidat Perbaikan (Terisolasi, Belum Diintegrasikan)

### A. Kandidat Perbaikan Face Photo Crop
- **Padding proporsional** (mis. 4–6% pada sisi bounding box, tetap di-clamp ke batas gambar).
- **Aspect-ratio guard** (clamp lembut ke rentang rasio pasfoto ~`0.65–0.85` tanpa stretching/distorsi).
- **Keep existing color detector** + `3:4` fallback sebagai baseline pembanding.

### B. Kandidat Perbaikan KTP Document Crop
- **Blur gate** ringan di depan (`KtpBlurDetectorPrototype`, downsample `240px`, Variance of Laplacian).
- **Boundary validation** (pastikan rasio hasil crop wajar `1.5858 ± 15%` dan retensi token teks tepi `>= 85%`; jika tidak yakin, jangan paksakan crop).
- **4-point perspective warp** memanfaatkan `DocumentCropper` existing.

---

## 4. Rencana Benchmark & Status Pengukuran
| Metrik | Face Photo Crop | KTP Document Crop | Status |
|---|---|---|---|
| **Sebelum vs sesudah (gambar input/output, koordinat, dimensi)** | Perlu dataset KTP anonim | Perlu dataset KTP anonim | Menunggu dataset |
| **Face retention / centering / head-chin clipping** | Evaluasi visual + rasio | — | Menunggu dataset |
| **Card boundary / 4-corner / text retention / OCR readability** | — | Evaluasi via [ktp_preprocessing_benchmark.dart](ktp_preprocessing_benchmark.dart) | Menunggu dataset |
| **CPU, waktu proses, peak RAM (`VmHWM`)** | Android `vivo_1901` (4 GB) & target 2 GB | Android `vivo_1901` (4 GB) & target 2 GB | Menunggu pengujian device |

> Tidak ada angka akurasi atau benchmark fiktif yang dilaporkan.

---

## 5. Risiko & Kompatibilitas Perangkat
- **Android RAM 2 GB**: decode penuh `img.decodeImageFile` + `bakeOrientation` adalah operasi memori terbesar; pastikan Face Photo Crop dan Document Crop dijalankan **berurutan (sequential)**, bukan paralel, dan jangan menambah dependency baru.
- **iPhone 13+**: RAM dan CPU memadai untuk kedua pipeline.
- **Risiko terhadap OCR**: over-aggressive perspective warp pada sudut yang salah dapat memotong teks pinggir; wajib ada *boundary validation fallback* ke gambar asli/crop existing.

---

## 6. Rekomendasi Urutan Implementasi
1. Selesaikan **kalibrasi threshold Blur Detection** di `vivo_1901` menggunakan [KTP_BLUR_DETECTOR_VIVO_1901.md](KTP_BLUR_DETECTOR_VIVO_1901.md).
2. Tambahkan **boundary validation & padding aman** pada kandidat Face Photo Crop dan KTP Document Crop di harness benchmark (terpisah dari `lib/`).
3. Bandingkan hasil sebelum vs sesudah pada dataset KTP anonim + perangkat nyata.
4. Baru minta persetujuan untuk integrasi ke `lib/`.

**STOP — audit selesai, belum ada kode production yang diubah.**
