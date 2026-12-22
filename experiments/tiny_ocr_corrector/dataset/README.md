# Pilot Dataset KTP Anonim (Tahap 4)

Target awal: **30–50 dokumen KTP anonim** sebelum training model.

## Struktur Folder
```text
dataset/
├── images/
│   ├── doc_0001.jpg
│   └── doc_0002.jpg
├── ground_truth/
│   ├── doc_0001.json
│   └── doc_0002.json
└── ocr_results/
    ├── doc_0001.json
    └── doc_0002.json
```

## Aturan Data & Privasi
1. **Wajib dianonimkan** (foto & JSON tidak boleh mengandung NIK, nama, atau alamat asli).
2. **`nik` dikecualikan** dari `ground_truth/` dan `ocr_results/` untuk training corrector.
3. **Ground truth diverifikasi manusia** (`verified_by_human: true`).
4. **Jangan commit** foto asli maupun JSON dokumen nyata ke git — hanya file `.sample.json` yang menjadi contoh skema.
5. Setelah 30–50 dokumen terkumpul, bandingkan pola error nyata di `ocr_results/` vs `ground_truth/` terhadap generator sintetis sebelum memulai training.
