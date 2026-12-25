## 1.4.0

### Dynamic KTP Tracking Release
- Added real-time 4-corner visual KTP tracking overlay (`KtpCameraScreen` & `SmartDocumentCameraScreen` for `SmartDocumentType.ktp`) powered by `KtpVisualDetector.detectLiveCardQuad` without running full OCR on every frame.
- Added perspective-aware yellow/amber corner brackets (`drawTrackedKtpQuadBrackets`) that follow card position, tilt, rotation, and distance with `KtpPreviewViewportTransform` across portrait and landscape orientations (`NV21`, `YUV420_888`, `BGRA8888`, `BoxFit.cover`).
- Added temporal corner canonicalization & adaptive EMA smoothing (`KtpTrackingSmoother`) with 60 FPS UI interpolation, persistent background worker isolate execution (`KtpLiveTracker`), `135 ms` throttling, and fast tracking-loss recovery back to static placement guides (hiding the static pasfoto silhouette during active tracking so only one adaptive guide renders).
- Added stabilization detection (`searching` → `tracking` → `locked`) with stronger glow highlight and the compact `Posisi KTP Stabil` indicator (`KtpTrackingStatusBadge`).
- Hardened camera image-stream stop/resume/pause/dispose lifecycle around shutter capture, gallery picking, and app backgrounding with zero changes to OCR parsing, `KtpModel`, or validation thresholds.

## 1.3.2

### Pub.dev Package Showcase, Metadata & Code Quality
- Added `screenshots`, `topics`, and `documentation` metadata in `pubspec.yaml` with package logo (`screenshots/logo.png`), hero banner (`screenshots/banner.png`), and updated `README.md` presentation.
- Resolved all remaining analyzer `info` notices (`withValues(alpha: ...)` and flow-control braces) and fixed `dart doc` reference warnings.

## 1.3.1

### Camera Quality Validation & Error Lifecycle Fix
- Fixed false rejection in `KtpExtractor.validateKtpReadability` where clear, legible e-KTP captures (all mandatory fields, structural validity, `secondaryReadable >= 3`, `textConfidence >= 0.60`, `pipelineConfidence >= 1.0`, `addressMatchConfidence >= 0.80`, and `confidenceScore >= minConfidenceScore`) were rejected solely because `needsVerification` multi-pass caps lowered `fieldValidationConfidence` below `0.65`, while preserving strict `isDukcapilReady` / `fieldsNeedingVerification` checks and continuing to reject non-KTP, blurry, or glared captures.
- Added `KtpQualityDiagnostics` (`kDebugMode` telemetry) logging per-frame `sharpness`, `glare`, `brightness`, `docConf`, `corners`, `textConf`, `fieldValConf`, `pipeConf`, `score`, `decision`, and exact `rejectionReason` without adding duplicate crop passes or altering global thresholds.
- Improved SnackBar and async scan lifecycle in `KtpCameraScreen`, `SmartDocumentCameraScreen`, and `showCustomSnackBar` (`clearSnackBars()` + `_scanEpoch` guard) so stale error banners from earlier failed frames never linger across new captures.

## 1.3.0

### Crop-First OCR-Free Pipeline & Orientation Correction
- Added OCR-free visual KTP card detection (`KtpVisualDetector`) and `KtpExtractor.detectAndCropKtp` to isolate, deskew, and perspective-rectify ID-1 cards (`1.5858:1`) with safe padding *before* running OCR.
- Added full `0°`, `90°`, `180°`, and `270°` orientation normalization, visual upright-vs-inverted (`0°` vs `180°`) detection, and selective dual-orientation OCR fallback for ambiguous rotations.
- Added `KtpExtractor.extractKtpWithPipeline` returning `KtpExtractionPipelineResult` with three independent statuses:
  - `documentDetectionStatus` (`detected`, `alreadyCropped`, `fallbackOriginal`)
  - `documentExtractionStatus` (`extracted`, `partial`, `failed`)
  - `dataValidationStatus` (`readyForDukcapil`, `needsVerification`, `unreadableOrIncomplete`)
- Preserved untouched original input via `KtpCropResult.effectiveImageForOcr` (`fallbackOriginal`) whenever card boundaries cannot be isolated confidently, preventing destructive crops from breaking OCR.
- All camera, gallery, and file flows share the unified crop-first pipeline and run 100% locally on-device with no image uploads.

### Accuracy, Readiness & Confidence Calibration
- Separated `isStructurallyValid` from conservative `isDukcapilReady` so normalized/inferred NIKs, conflicting multi-pass values, or critical `fieldsNeedingVerification` blockers are never silently marked Dukcapil-ready.
- Added granular confidence metrics on `KtpModel`: `pipelineConfidence`, `textConfidence`, `fieldValidationConfidence`, `addressMatchConfidence`, and `fieldConfidences`.
- Hardened KTP field parsers for `BELUM KAWIN` OCR variants, early validated NIK fallback ordering, address vs `RT/RW` boundary separation, Roman numerals in addresses, `Tempat/Tgl Lahir` prefix cleanup, `SEUMUR HIDUP` vs signature date disambiguation, resolution-independent/skew-tolerant `findInlineLines`, and strict non-value exclusion guards (`PROVINSI`, NIK, labels) on `name`, `placeBirth`, `address`, and `subDistrict`.

### Performance, Example Inspector & Packaging
- Optimized high-resolution card rectification (`Interpolation.linear` in `copyRectify` and reused downscaled buffers in `KtpVisualDetector`) while keeping full rectified output resolution.
- Added `KtpProcessingInspectorScreen` in the example app for local visual inspection of intermediate crop/orientation stages.
- Aligned minimum iOS deployment target to **15.5** across `smart_id_extractor.podspec`, Swift Package Manager (`Package.swift`), and documentation, updated podspec metadata, and cleaned unused test assets/experiments via `.pubignore`.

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
