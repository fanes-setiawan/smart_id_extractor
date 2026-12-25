<p align="center">
  <img src="https://raw.githubusercontent.com/fanes-setiawan/smart_id_extractor/main/screenshots/banner.png" alt="smart_id_extractor logo banner" width="680" />
</p>

<p align="center">
  <a href="https://pub.dev/packages/smart_id_extractor"><img src="https://img.shields.io/pub/v/smart_id_extractor.svg" alt="pub package" /></a>
  <a href="https://pub.dev/packages/smart_id_extractor/score"><img src="https://img.shields.io/pub/points/smart_id_extractor?color=2E8B57&label=pub%20points" alt="pub points" /></a>
  <a href="https://pub.dev/packages/smart_id_extractor/score"><img src="https://img.shields.io/pub/likes/smart_id_extractor" alt="pub likes" /></a>
  <a href="https://github.com/fanes-setiawan/smart_id_extractor/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue.svg" alt="License: Apache-2.0" /></a>
  <a href="https://pub.dev/packages/smart_id_extractor"><img src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-02569B.svg" alt="Platform Android | iOS" /></a>
</p>

<p align="center">
  An intelligent, on-device Flutter OCR and computer-vision library for extracting and validating Indonesian ID Cards (<strong>e-KTP</strong>), Family Cards (<strong>KK</strong>), Driver Licenses (<strong>SIM</strong>), Health Certificates (<strong>Surat Sehat</strong>), and International <strong>Passports</strong> (MRZ).
</p>

---

## ✨ Features

- 🇮🇩 **KTP Extraction**: High-accuracy OCR parsing for NIK, Name, Place/Date of Birth, Gender, Address, RT/RW, Kelurahan/Desa, Kecamatan, Religion, Marital Status, Occupation, Nationality, Province, and City.
- 👨‍👩‍👧‍👦 **Kartu Keluarga (KK) Validation & Extraction**:
  - Identifies whether an uploaded photo or document is a valid Indonesian Family Card (Kartu Keluarga).
  - Configurable rules: mandatory 16-digit Nomor KK, header, Kepala Keluarga, address, keywords, and expected NIK/name/Nomor KK cross-checks.
  - Returns `KartuKeluargaValidationResult` with confidence, failed requirements, and an extracted `KartuKeluargaModel` (including family members).
- 📷 **Smart KTP Camera Screen**:
  - Real-time Dynamic KTP Tracking Frame that follows all four physical e-KTP corners across tilt, rotation, and distance with `Posisi KTP Stabil` lock-on feedback, tap-to-focus, flash/switch camera, and manual or gallery capture.
  - Customizable UI: toggle gallery picker (`enableGallery`), custom accent/loading colors (`loadingColor`), and guidance text.
  - Automatic visual ID-1 card crop, perspective deskew, and zoomed multi-pass OCR.
- 👤 **Smart Face Camera (Profile Verification)**:
  - Clean head & ears silhouette guidance frame.
  - Live face detection with pose angle validation (Euler X/Y/Z) to ensure frontal alignment.
  - Automatic 1:1 square crop (720x720 px, JPEG 85%) for profile/biometric records.
- 📄 **Multi-Document Flow Support**:
  - Step-by-step camera flow for KTP, SIM, Kartu Keluarga, and Surat Sehat with document-specific watermarks, status badges, and guidelines (passports are handled by the MRZ extractor).
- 🛂 **Passport MRZ Extraction**:
  - Extracts Machine Readable Zone (MRZ - TD3 standard) data with check digit verification.
  - Extracts passport number, issuing country, nationality, surname, given names, date of birth, expiration date, and gender.
- ⚡ **Offline & Private**: Fully on-device processing using Google ML Kit and TensorFlow Lite without sending sensitive identity documents to third-party servers.

---

## 📸 Screenshots & Showcase

| KTP Scanner & Frame | KTP Extraction Result | Face Camera with Guide | Document Step Flow |
|:---:|:---:|:---:|:---:|
| <img src="https://raw.githubusercontent.com/fanes-setiawan/smart_id_extractor/main/screenshots/ktp_scanner.jpg" width="200" alt="KTP Scanner"/> | <img src="https://raw.githubusercontent.com/fanes-setiawan/smart_id_extractor/main/screenshots/ktp_result.jpg" width="200" alt="KTP Result"/> | <img src="https://raw.githubusercontent.com/fanes-setiawan/smart_id_extractor/main/screenshots/face_camera.jpg" width="200" alt="Face Camera"/> | <img src="https://raw.githubusercontent.com/fanes-setiawan/smart_id_extractor/main/screenshots/document_stepper.jpg" width="200" alt="Document Stepper"/> |

---

## 🚀 Getting Started

Add `smart_id_extractor` to your `pubspec.yaml`:

```yaml
dependencies:
  smart_id_extractor: ^1.4.0
```

or run:

```bash
flutter pub add smart_id_extractor
```

---

## ⚙️ Platform Setup

### 📱 Android

1. Ensure your `android/app/build.gradle` has `minSdkVersion` 21 or higher:

```groovy
android {
    defaultConfig {
        minSdkVersion 21
        targetSdkVersion 34
    }
}
```

2. Add camera and storage permissions in `android/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" />
<uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
```

3. (Optional) For multi-language OCR enhancement, add to `android/app/build.gradle`:

```groovy
dependencies {
    implementation 'com.google.mlkit:text-recognition-chinese:16.0.0'
    implementation 'com.google.mlkit:text-recognition-devanagari:16.0.0'
    implementation 'com.google.mlkit:text-recognition-japanese:16.0.0'
    implementation 'com.google.mlkit:text-recognition-korean:16.0.0'
}
```

---

### 🍏 iOS

> Supports both **CocoaPods** and **Swift Package Manager (SPM)** (iOS 15.5+, Swift 5.9).

1. Set iOS Deployment Target to **15.5.0** or newer in `ios/Podfile`:

```ruby
platform :ios, '15.5.0'

$iOSVersion = '15.5.0'

post_install do |installer|
  installer.pods_project.build_configurations.each do |config|
    config.build_settings["EXCLUDED_ARCHS[sdk=*]"] = "armv7"
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = $iOSVersion
  end

  installer.pods_project.targets.each do |target|
    flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      if Gem::Version.new($iOSVersion) > Gem::Version.new(config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'])
        config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = $iOSVersion
      end
    end
  end
end
```

2. Add camera and photo library usage descriptions in `ios/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>This app requires camera access to scan identity documents.</string>
<key>NSPhotoLibraryUsageDescription</key>
<string>This app requires photo library access to select document images.</string>
```

---

## 📖 Usage Guide

### 1. Live Camera KTP Scanner

Push `KtpCameraScreen` and await a `KtpCameraResult` (extracted model, captured image, and optional pasfoto crop). Use `onSuccess` instead of `Navigator.pop` if you want to handle the result in-place:

```dart
import 'package:flutter/material.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';

Future<void> scanKtpWithCamera(BuildContext context) async {
  final KtpCameraResult? result = await Navigator.of(context)
      .push<KtpCameraResult>(
    MaterialPageRoute(
      builder: (_) => KtpCameraScreen(
        enableGallery: true,
        loadingColor: Colors.blueAccent,
      ),
    ),
  );

  if (result != null) {
    print('NIK: ${result.model.nik}');
    print('Nama: ${result.model.name}');
    print('Alamat: ${result.model.address}');
    print('Provinsi: ${result.model.provinsi}');
    print('Kota/Kabupaten: ${result.model.city}');
    print('Gambar: ${result.imageFile.path}');
    print('Pasfoto: ${result.photoFile?.path}');
  }
}
```

---

### 2. Extract from an Existing KTP Image File

If you already have a `File` (from an image picker or file system):

```dart
import 'dart:io';
import 'package:smart_id_extractor/smart_id_extractor.dart';

Future<void> extractFromImage(File imageFile) async {
  // 1. (Optional) Auto-crop card boundary
  File? croppedImage = await SmartExtractorPro.cropImageForKtp(imageFile);
  File fileToProcess = croppedImage ?? imageFile;

  // 2. Perform OCR extraction
  KtpModel ktp = await SmartExtractorPro.extractKtp(fileToProcess);

  print('NIK: ${ktp.nik}');
  print('Nama: ${ktp.name}');
  print('Tempat/Tgl Lahir: ${ktp.birthPlace}, ${ktp.birthDay}');
}
```

---

### 3. Kartu Keluarga (KK) Validation & Extraction

Validate an uploaded document and extract its header metadata plus family members. Use `validateKartuKeluarga` when you need the checks; `extractKartuKeluarga(file)` returns only the data model:

```dart
import 'dart:io';
import 'package:smart_id_extractor/smart_id_extractor.dart';

Future<void> processKartuKeluarga(File imageFile) async {
  const options = KartuKeluargaValidationOptions(
    requireNomorKk: true,         // wajib nomor KK 16 digit
    requireHeader: true,          // wajib kata "KARTU KELUARGA"
    requireKepalaKeluarga: false, // opsional
    requireAddress: false,        // opsional
    minKeywordMatches: 3,
    // expectedNomorKk / expectedNik / expectedName: cross-check identitas
  );

  final result = await SmartExtractorPro.validateKartuKeluarga(
    imageFile,
    options: options,
  );

  if (!result.isValid) {
    print('❌ Bukan KK valid: ${result.missingRequirements.join(', ')}');
    return;
  }

  print('✅ KK valid (confidence: ${(result.confidence * 100).toStringAsFixed(1)}%)');
  final kk = result.data;
  if (kk == null) return;

  print('Nomor KK: ${kk.nomorKk}');
  print('Kepala Keluarga: ${kk.namaKepalaKeluarga}');
  print('Alamat: ${kk.alamat}');
  print('RT/RW: ${kk.rtRw}');
  print('Desa/Kelurahan: ${kk.desaKelurahan}');
  print('Kecamatan: ${kk.kecamatan}');
  print('Kabupaten/Kota: ${kk.kabupatenKota}');
  print('Provinsi: ${kk.provinsi}');
  print('Jumlah anggota: ${kk.anggotaKeluarga.length}');
}
```

`validateKartuKeluargaFromText(rawText)` and `extractKartuKeluargaFromText(rawText)` are available for pre-existing OCR text.

---

### 4. Passport MRZ Extraction

Extract Machine Readable Zone (MRZ) details from passport images:

```dart
import 'dart:io';
import 'package:smart_id_extractor/smart_id_extractor.dart';

Future<void> processPassport(File imageFile) async {
  PassportModel passport = await SmartExtractorPro.extractPassport(imageFile);

  print('Document Number: ${passport.passportNumber}');
  print('Country: ${passport.issuingCountry}');
  print('Nationality: ${passport.nationality}');
  print('Surname: ${passport.surname}');
  print('Given Names: ${passport.givenNames}');
  print('Date of Birth: ${passport.birthDate}');
  print('Expiry Date: ${passport.expiryDate}');
  print('Gender: ${passport.gender}');
}
```

### 5. Strict KTP extraction & identity cross-check

For low-quality photos, run the zoomed multi-pass extractor and validate against a registered NIK/name:

```dart
final options = KtpValidationOptions(
  expectedNik: '3171...', // 16 digit
  expectedName: 'NAMA LENGKAP',
  strictReadability: true,
  minConfidenceScore: 0.80,
);
final model = await SmartExtractorPro.extractKtpWithZoomFallback(
  primaryImage: croppedFile,
  originalImage: originalFile,
  options: options,
);
final check = SmartExtractorPro.validateKtpReadability(model, options: options);
if (!check.isValid) print(check.errorMessage);
```

### 6. OCR-free KTP detection, crop-first pipeline & fallback

When building custom capture or preview flows, `KtpExtractor.detectAndCropKtp` and `KtpExtractor.extractKtpWithPipeline` follow a **Detect → Crop → Orientation Correction → OCR → Field Extraction** flow. All processing runs **100% locally on-device** using ML Kit and local image processing — no photos or identity data are uploaded.

```dart
import 'dart:io';
import 'package:smart_id_extractor/smart_id_extractor.dart';

Future<void> runCropFirstPipeline(File imageFile) async {
  // Stage 1: OCR-free KTP boundary detection & ID-1 perspective crop
  final KtpCropResult crop = await KtpExtractor.detectAndCropKtp(imageFile);

  if (crop.detectionStatus == KtpDocumentDetectionStatus.fallbackOriginal) {
    // Card boundaries could not be isolated confidently;
    // crop.effectiveImageForOcr keeps the untouched original image instead of force-cropping.
    print('Crop fallback (${crop.method}): ${crop.fallbackReason}');
  }

  // Full pipeline returning 3 separated statuses
  final KtpExtractionPipelineResult result =
      await KtpExtractor.extractKtpWithPipeline(imageFile);

  print('1. Detection status:  ${result.documentDetectionStatus}');
  print('2. Extraction status: ${result.documentExtractionStatus}');
  print('3. Validation status: ${result.dataValidationStatus}');

  final KtpModel ktp = result.ktpModel;
  print('Structurally valid: ${ktp.isStructurallyValid}');
  print('Dukcapil ready:     ${ktp.isDukcapilReady}');
  print('Verify fields:      ${ktp.fieldsNeedingVerification}');

  if (!result.readability.isValid) {
    print('Readability check:  ${result.readability.errorMessage}');
  }
}
```

### 7. SIM & Surat Keterangan Sehat

```dart
final sim = await SmartExtractorPro.validateSim(
  simFile,
  options: const SimValidationOptions(
    expectedName: 'NAMA LENGKAP',
    expectedGolongan: 'B',
  ),
);
if (!sim.isValid) print(sim.failureReason);

final sehat = await SmartExtractorPro.validateSuratSehat(
  sehatFile,
  options: const SuratSehatValidationOptions(simpleKeywordMode: true),
);
if (sehat.isValid) print(sehat.data?.nama);
```

---

## 📊 Models Reference

### `KtpModel`
| Property | Type | Description |
| :--- | :--- | :--- |
| `nik` | `String?` | 16-digit National Identity Number |
| `name` | `String?` | Full name as stated on KTP |
| `birthPlace` | `String?` | Place of birth |
| `birthDay` | `String?` | Date of birth (DD-MM-YYYY) |
| `gender` | `String?` | LAKI-LAKI / PEREMPUAN |
| `address` | `String?` | Street address |
| `rt` / `rw` | `String?` | RT and RW numbers |
| `subDistrict` | `String?` | Kelurahan or Desa |
| `kecamatan` | `String?` | District (Kecamatan) |
| `religion` | `String?` | Stated religion |
| `marital` | `String?` | Marital status (KAWIN / BELUM KAWIN, etc.) |
| `occupation` | `String?` | Occupation |
| `nationality` | `String?` | WNI / WNA |
| `provinsi` | `String?` | Province |
| `city` | `String?` | City or Regency |
| `validUntil` | `String?` | `SEUMUR HIDUP` or `DD-MM-YYYY` |
| `bloodType` | `String?` | Blood type |
| `rawText` | `String?` | Raw OCR text |
| `confidenceScore` | `double` | Overall confidence summary, `0.0`–`1.0` |
| `pipelineConfidence` | `double` | OCR pipeline & multi-pass merge confidence, `0.0`–`1.0` |
| `textConfidence` | `double` | Engine raw text-line confidence average, `0.0`–`1.0` |
| `fieldValidationConfidence` | `double` | Format & cross-field rule confidence, `0.0`–`1.0` |
| `addressMatchConfidence` | `double` | Region/NIK administrative consistency score, `0.0`–`1.0` |
| `fieldConfidences` | `Map<String, double>` | Per-field confidence scores |
| `fieldsNeedingVerification` | `List<String>` | Fields flagged for manual review |
| `isStructurallyValid` | `bool` | Core fields (`nik`, `name`, `birthDay`, `gender`) satisfy structural rules |
| `isDukcapilReady` | `bool` | Mandatory fields valid, consistent, and free of critical verification blockers |
| `validationNotes` | `List<String>` | Automatic corrections and warnings |

### `KtpExtractionPipelineResult` & `KtpCropResult`
- `documentDetectionStatus` (`KtpDocumentDetectionStatus`): `detected`, `alreadyCropped`, or `fallbackOriginal` (keeps `effectiveImageForOcr` pointing to the original input).
- `documentExtractionStatus` (`KtpOcrExtractionStatus`): `extracted`, `partial`, or `failed`.
- `dataValidationStatus` (`KtpDataValidationStatus`): `readyForDukcapil`, `needsVerification`, or `unreadableOrIncomplete`.
- All image preprocessing, card detection, orientation correction, and OCR run **100% locally on-device** with no network calls or image uploads.

### `KartuKeluargaModel`
| Property | Type | Description |
| :--- | :--- | :--- |
| `nomorKk` | `String?` | 16-digit Family Card Number (sanitized) |
| `namaKepalaKeluarga` | `String?` | Name of the head of family |
| `alamat` | `String?` | Family address |
| `rt` / `rw` | `String?` | RT and RW numbers |
| `rtRw` | `String?` | Formatted `RT / RW` getter |
| `desaKelurahan` | `String?` | Village / Urban village |
| `kecamatan` | `String?` | District |
| `kabupatenKota` | `String?` | Regency or City |
| `provinsi` | `String?` | Province |
| `kodePos` | `String?` | Postal code |
| `anggotaKeluarga` | `List<KartuKeluargaAnggotaModel>` | Parsed family members |
| `rawText` | `String?` | Raw OCR text |

Validation details (`isValid`, `confidence`, `missingRequirements`, `data`) live in `KartuKeluargaValidationResult`, returned by `validateKartuKeluarga`.

### `PassportModel`
| Property | Type | Description |
| :--- | :--- | :--- |
| `passportNumber` | `String?` | Passport document number |
| `issuingCountry` | `String?` | 3-letter issuing country code (e.g. IDN) |
| `nationality` | `String?` | 3-letter nationality code |
| `surname` | `String?` | Primary surname / family name |
| `givenNames` | `String?` | Given names |
| `birthDate` | `String?` | Date of birth (YYMMDD) |
| `expiryDate` | `String?` | Passport expiration date (YYMMDD) |
| `gender` | `String?` | M / F / < |
| `personalNumber` | `String?` | Personal number from MRZ line 2 |
| `compositeCheckDigit` | `String?` | MRZ composite check digit |
| `mrz1` / `mrz2` | `String?` | Raw MRZ lines |

---

## 🤝 Backward Compatibility

If your project previously used `KtpExtractor` or `KtpKkExtractor`, you can continue using them seamlessly:

```dart
typedef SmartExtractorPro = KtpExtractor;
typedef KtpKkExtractor = KtpExtractor;
```

All import styles are supported:
- `import 'package:smart_id_extractor/smart_id_extractor.dart';` (recommended)
- `import 'package:smart_id_extractor/ktp_extractor.dart';`
- `import 'package:smart_id_extractor/ktp_kk_extractor.dart';`

---

## 📄 License & Attribution

- Developed and maintained by [Fanes Setiawan](https://github.com/fanes-setiawan).
- References and inspiration from [MNC Identifier OCR](https://pub.dev/packages/mnc_identifier_ocr).
- Issues and contributions: [GitHub Issues](https://github.com/fanes-setiawan/smart_id_extractor/issues).
