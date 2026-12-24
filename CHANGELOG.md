## 1.2.2

### Static Analysis & iOS Swift Package Manager
- Fixed returning a `Future` without `await` inside a `try` block in `DocumentCropper.cropDocument`.
- Added direct `path_provider` and `google_mlkit_text_recognition` dependencies to `example/pubspec.yaml` to resolve `depend_on_referenced_packages` lints.
- Added Swift Package Manager (SPM) support for iOS (`ios/smart_id_extractor/Package.swift`) and unified the iOS plugin source with CocoaPods under `ios/smart_id_extractor/Sources/smart_id_extractor/SmartIdExtractorPlugin.swift`.

## 1.2.1

### KTP Validation & Testing
- Added `validationNotes` warnings in `_finalizeModel` when OCR `gender` or `birthDay` mismatches the values encoded in NIK (without auto-correcting identity fields or changing `confidenceScore` weights).
- Added KTP cross-validation regression tests covering gender/birth date match & mismatch and the `0.80` confidence score boundary.
- Added isolated `benchmark/` harness and `experiments/tiny_ocr_corrector/` research prototype outside `lib/`.

## 1.2.0

### KTP — Strict multi-pass validation
- Added `KtpValidationOptions` and `KtpReadabilityResult` with `validateKtpReadability`, providing optional expected NIK/name cross-checks, strict field readability, and actionable Indonesian error messages.
- Added `extractKtpWithZoomFallback`: runs OCR on the primary crop, original image, secondary image, and zoomed KTP bands (`text_col`, `upper`, `lower`, `gray_enh`), then merges the best candidates via `pickBestAndMerge`. Temporary files are cleaned up automatically.
- Quality ranking now rewards plausible NIKs, NIK/region and NIK/birth/gender consistency, complete RT/RW, readable region fields, and overall field coverage.

### Identity cross-validation
- Added `document_identity_matcher.dart` for 16-digit NIK/KK matching (including OCR lookalike digits and tightly controlled single-digit blur rescue) and Indonesian name matching (titles, abbreviations, OCR blur).
- KK, SIM, and KTP validation can now enforce `expectedNomorKk`, `expectedNik`, `expectedName`, and `expectedGolongan`.

### Cropping & camera
- Reworked `DocumentCropper` with perspective-quad refinement for SIM/KK/Surat Sehat, enhanced OCR copies, zoomed table bands, and 90/270 orientation rescue.
- Added `CameraLifecycleCoordinator` to serialize camera release/open across screens and retry resolution presets safely.
- `SmartDocumentCameraScreen` gained per-document validation options, stepper/watermark/guidance updates, submit/skip/help hooks, and multi-pass OCR fallbacks.
- `KtpCameraScreen` uses viewport crop, text-guided card crop, pasfoto crop, zoom fallback, and configurable loading color/gallery visibility.

### Document helpers & tests
- SIM: improved golongan/nomor SIM/nama detection plus class and name cross-checking.
- Surat Sehat: added `simpleKeywordMode` for simple or handwritten certificates.
- KK: more resilient header/nomor KK parsing and family-member extraction.
- Expanded regression coverage for KTP extraction, NIK validation, KK, SIM, Surat Sehat, crop geometry, and camera configuration.

## 1.1.1

### Performance & Extraction Optimizations
- **Optimized RT/RW Parsing (`parseRtRwCandidate`)**:
  - Implemented lightweight, zero-overhead regex parser for RT/RW fields.
  - Multi-delimiter resilience: supports `/`, `-`, `:`, `.`, spaces, and explicit `RT ... RW ...` text.
  - Seamless 6-digit handling when slash delimiters are unread/faint on worn cards (e.g. `001007` -> `001` / `007`).
  - Target-area OCR character disambiguation (`O`/`D` -> `0`, `I`/`l`/`|` -> `1`, `B` -> `8`, `S` -> `5`).
  - Edge-case correction for non-existent civil registry `000` RT numbers.

## 1.1.0

### Major Improvements & Enterprise AI Capabilities
- **Enterprise-Grade Smart Cross-Validation**:
  - Added official Indonesian civil registry region code mapping (`KtpRegionData`) for all 38 provinces and major regencies/cities.
  - Automatic cross-validation between NIK region prefix (2-digit province, 4-digit regency) and OCR header text with automatic fallback filling.
  - Consistency verification between NIK birthday & gender bits against extracted text.
  - Added `confidenceScore` (0.0 to 1.0), `isDukcapilReady` flag, and `validationNotes` to `KtpModel`.
- **Advanced OCR Noise & Glue Resilience**:
  - Implemented dynamic regex boundary cleaners for OCR misreads on birth place labels (`/TAL`, `VTAL`, `GL`, `IGL`, `TGILAHIR`).
  - Added glued label and value separation for sub-districts and districts (e.g. `KECAMATANEPUS` -> `TEPUS`, `KeVDesaEPIS` -> `EPIS`).
  - Added address roman numeral normalization (e.g. `IHI` -> `III`, `IH` -> `II`).
  - Protected marital status against word-gluing truncation (`BELUM KAWIN` / `BELUMKAWIN` preserved without slicing into `KAWIN`).
- **High-Performance LRU OCR Caching**:
  - Added `recognizeFile` in `ocr.dart` with single shared recognizer and LRU cache to prevent redundant OCR passes between cropping and extraction flows.
- **Structural NIK Validation (`isPlausibleNik`)**:
  - Rejects random 16-digit noise and validates real Kemendagri NIK structure (valid province, day, month, and non-zero serial).

## 1.0.0

### Major Features
- **Rebranding & Identity**: Renamed package to `smart_id_extractor` for intelligent, comprehensive document extraction (KTP, Kartu Keluarga, and Passports).
- **Kartu Keluarga (KK) OCR & Validation**:
  - Added `extractKartuKeluarga(File image, {KartuKeluargaValidationOptions? options})` to extract and validate Indonesian Family Cards (Kartu Keluarga).
  - Added configurable `KartuKeluargaValidationOptions` to enforce strict or relaxed verification rules:
    - Mandatory Nomor KK check (`requireNomorKk`) with 16-digit normalization.
    - Header detection (`requireHeaderTitle`: "KARTU KELUARGA").
    - Kepala Keluarga detection (`requireKepalaKeluarga`).
    - Table column detection (`requireTableHeaders`: NIK, Nama Lengkap, Jenis Kelamin, etc.).
    - Alamat block detection (`requireAlamat`).
    - Configurable minimum criteria match score (`minRequiredMatches`).
  - Added `KartuKeluargaModel` providing structured data (Nomor KK, Nama Kepala Keluarga, Alamat, RT/RW, Desa/Kelurahan, Kecamatan, Kabupaten/Kota, Provinsi, Kode Pos) along with validation confidence score and failure diagnostics.
- **Enhanced Live Camera Screen (`startKtpCamera`)**:
  - Real-time animated flexible frame overlay with smooth quadrilateral card corner interpolation.
  - Added `enableGalleryPicker` option (boolean) to show or hide the gallery button inside the camera screen.
  - Added `loadingColor` customizer for clean, minimalist loading indicator during image processing.
  - Improved error handling when users cancel gallery picking or dismiss the camera.
- **Passport MRZ Extraction**:
  - Built-in MRZ (Machine Readable Zone - TD3) parser with checksum verification for international passports.
- **Backward Compatibility**:
  - Added `typedef SmartExtractorPro = KtpExtractor;` and `typedef KtpKkExtractor = KtpExtractor;`.
  - Maintained `package:smart_id_extractor/ktp_extractor.dart` and `package:smart_id_extractor/ktp_kk_extractor.dart` exports so existing implementations continue to function seamlessly.

## 0.0.3

### Major Features
- **MRZ Passport Detection and Extraction**: Added passport scanning functionality with Machine Readable Zone (MRZ) support
  - `PassportModel` class for structured passport data extraction
  - MRZ parsing for document type, issuing country, passport number, nationality, dates, and personal information
  
### Multi-Language Support
- **Enhanced Text Recognition**: Added ML Kit language-specific dependencies for improved OCR accuracy
  - Chinese text recognition support (`text-recognition-chinese:16.0.0`)
  - Devanagari text recognition support (`text-recognition-devanagari:16.0.0`) 
  - Japanese text recognition support (`text-recognition-japanese:16.0.0`)
  - Korean text recognition support (`text-recognition-korean:16.0.0`)

### Improvements
- Enhanced extraction methods with new passport processing capabilities
- Updated example app UI with tab navigation (KTP, KK, Passport)
- Extended utility functions for better text processing and image handling

## 0.0.2

- Added Province and City extraction support.

## 0.0.1

- Initial release with KTP image cropping and OCR text recognition.
