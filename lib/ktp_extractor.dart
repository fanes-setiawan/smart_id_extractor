import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:string_similarity/string_similarity.dart';
import 'utils/ext.dart';
import 'utils/ktp_region_data.dart';
import 'utils/ocr.dart';
import 'utils/utils.dart';

import 'models/kartu_keluarga_model.dart';
import 'models/kartu_keluarga_validation.dart';
import 'models/ktp_model.dart';
import 'models/ktp_validation.dart';
import 'models/passport_model.dart';
import 'models/sim_validation.dart';
import 'models/smart_document_type.dart';
import 'models/surat_sehat_model.dart';
import 'models/surat_sehat_validation.dart';
import 'utils/document_cropper.dart';
import 'utils/document_identity_matcher.dart';
import 'utils/kk_extractor_helper.dart';
import 'utils/sim_extractor_helper.dart';
import 'utils/surat_sehat_extractor_helper.dart';

export 'models/kartu_keluarga_model.dart';
export 'models/kartu_keluarga_validation.dart';
export 'models/ktp_camera_result.dart';
export 'models/ktp_model.dart';
export 'models/ktp_validation.dart';
export 'models/passport_model.dart';
export 'models/sim_validation.dart';
export 'utils/document_identity_matcher.dart';
export 'utils/sim_extractor_helper.dart';
export 'models/smart_document_type.dart';
export 'models/surat_sehat_model.dart';
export 'models/surat_sehat_validation.dart';
export 'ui/ktp_camera_screen.dart';
export 'ui/smart_document_camera_screen.dart';
export 'ui/smart_document_stepper_header.dart';
export 'ui/smart_document_watermark_painter.dart';
export 'ui/smart_face_camera_screen.dart';

/// A utility class for extracting information from KTP (Indonesian ID card) and Passport images.
class KtpExtractor {
  static const String _genderKey = 'gender';
  static const String _religionKey = 'religion';
  static const String _maritalKey = 'marital';
  static const String _nationalityKey = 'nationality';

  /// A map of expected words for certain fields to assist in data correction.
  static final Map<String, List<String>> _expectedWords = {
    _genderKey: ['LAKI-LAKI', 'PEREMPUAN'],
    _religionKey: [
      'ISLAM',
      'KRISTEN',
      'KATOLIK',
      'HINDU',
      'BUDDHA',
      'KHONGHUCU'
    ],
    _maritalKey: ['KAWIN', 'BELUM KAWIN'],
    _nationalityKey: ['WNI', 'WNA'],
  };

  /// Crops any document (KTP, Kartu Keluarga, Surat Sehat) neatly around its borders.
  static Future<File?> cropDocument(
    File imageFile,
    SmartDocumentType type,
  ) async {
    if (type == SmartDocumentType.ktp) {
      final ktpCrop = await cropImageForKtp(imageFile);
      if (ktpCrop != null) return ktpCrop;
    }
    return DocumentCropper.cropDocument(imageFile, type);
  }

  /// Crops the KTP area from the provided image.
  ///
  /// Uses high-precision text-guided ID-1 boundary detection for a neat, snug crop
  /// around the physical KTP card, with fallback to TensorFlow Lite object detection.
  ///
  /// [imageFile]: The image file containing the KTP.
  static Future<File?> cropImageForKtp(File imageFile) async {
    // 1. High-precision text-guided card boundary detection
    try {
      final RecognizedText recognizedText = await recognizeFile(imageFile);

      const List<String> ktpKeywords = [
        'PROVINSI',
        'KABUPATEN',
        'KOTA',
        'NIK',
        'AGAMA',
        'STATUS',
        'PERKAWINAN',
        'DARAH',
        'INDONESIA',
        'TEMPAT',
        'LAHIR',
        'ALAMAT',
        'ISLAM',
        'KRISTEN',
        'KATHOLIK',
        'HINDU',
        'BUDDHA',
        'PEKERJAAN',
        'BERLAKU',
      ];

      final String fullText = recognizedText.text.toUpperCase();
      int matchedKeywords = 0;
      for (final kw in ktpKeywords) {
        if (fullText.contains(kw)) matchedKeywords++;
      }

      bool hasNik = false;
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final digits = line.text.filterNumbersOnly();
          if (digits.length == 16) {
            hasNik = true;
            break;
          }
        }
        if (hasNik) break;
      }

      if (!hasNik) {
        final reg16 = RegExp(r'\b\d{16}\b');
        if (reg16.hasMatch(fullText.replaceAll(' ', ''))) {
          hasNik = true;
        }
      }

      if (hasNik || (matchedKeywords >= 2 && fullText.length >= 20)) {
        // 1. Calculate skew/tilt angle of the KTP card from text line orientations
        final List<double> angles = [];
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            if (line.cornerPoints.length >= 2) {
              final p0 = line.cornerPoints[0];
              final p1 = line.cornerPoints[1];
              final dx = (p1.x - p0.x).toDouble();
              final dy = (p1.y - p0.y).toDouble();
              if (dx.abs() >= 25) {
                final a = atan2(dy, dx) * 180.0 / pi;
                if (a.abs() <= 35.0) {
                  angles.add(a);
                }
              }
            }
          }
        }

        double tiltAngle = 0.0;
        if (angles.isNotEmpty) {
          angles.sort();
          tiltAngle = angles[angles.length ~/ 2];
        }

        final double rad = tiltAngle * pi / 180.0;
        final double cosT = cos(rad);
        final double sinT = sin(rad);

        // 2. Locate the primary KTP front card anchor (NIK or primary identity keywords)
        // This ensures that if the image contains both front and back cards, or multiple documents,
        // we only crop the FRONT card containing NIK and profile photo.
        TextLine? nikLine;
        double? nikV;
        double? nikU;
        double nikHeight = 0.0;

        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            final lineDigits = line.text.filterNumbersOnly();
            final upperLine = line.text.toUpperCase();
            if (lineDigits.length == 16 || upperLine.contains('NIK')) {
              nikLine = line;
              final r = line.boundingBox;
              nikU =
                  (r.left + r.width / 2) * cosT + (r.top + r.height / 2) * sinT;
              nikV = -(r.left + r.width / 2) * sinT +
                  (r.top + r.height / 2) * cosT;
              nikHeight = max(r.height.toDouble(), 15.0);
              break;
            }
          }
          if (nikLine != null) break;
        }

        // Dynamic scale factor derived from NIK line height:
        // In standard KTP, NIK line height is ~5.5% - 7.5% of card height.
        // Therefore, estimated card height ≈ nikHeight * 15.
        // Header is at most ~5.5 * nikHeight above NIK.
        // Footer is at most ~12.0 * nikHeight below NIK.
        // Right margin is at most ~20.0 * nikHeight from NIK center.
        final double maxAboveNik = nikHeight > 0 ? nikHeight * 6.5 : 800.0;
        final double maxBelowNik = nikHeight > 0 ? nikHeight * 14.0 : 1600.0;
        final double maxHorizNik = nikHeight > 0 ? nikHeight * 22.0 : 2500.0;

        // 3. Project relevant front-card text into the card's rotated frame (u, v)
        // u = along text line (width), v = perpendicular to text line (height)
        double minU = double.infinity;
        double maxU = double.negativeInfinity;
        double minV = double.infinity;
        double maxV = double.negativeInfinity;

        void updateUV(double x, double y) {
          final double u = x * cosT + y * sinT;
          final double v = -x * sinT + y * cosT;
          if (u < minU) minU = u;
          if (u > maxU) maxU = u;
          if (v < minV) minV = v;
          if (v > maxV) maxV = v;
        }

        // Front-card specific keywords (exclude back card texts like "KARTU TANDA PENDUDUK")
        const List<String> frontCardExclusiveKeywords = [
          'NIK',
          'PROVINSI',
          'KABUPATEN',
          'KOTA',
          'AGAMA',
          'STATUS',
          'PERKAWINAN',
          'TEMPAT',
          'LAHIR',
          'ALAMAT',
          'ISLAM',
          'KRISTEN',
          'KATHOLIK',
          'HINDU',
          'BUDDHA',
          'PEKERJAAN',
          'BERLAKU',
          'SEUMUR',
        ];

        for (final block in recognizedText.blocks) {
          final blockText = block.text.toUpperCase();

          // Reject blocks from back card
          if (blockText.contains('KARTU TANDA PENDUDUK') &&
              !blockText.contains('NIK')) {
            continue;
          }

          // If NIK anchor was detected, enforce dynamic vertical and horizontal proximity
          if (nikV != null && nikU != null) {
            final r = block.boundingBox;
            final double cv =
                -(r.left + r.width / 2) * sinT + (r.top + r.height / 2) * cosT;
            final double cu =
                (r.left + r.width / 2) * cosT + (r.top + r.height / 2) * sinT;
            final double vDiff = cv - nikV;
            if (vDiff < -maxAboveNik || vDiff > maxBelowNik) {
              continue;
            }
            if ((cu - nikU).abs() > maxHorizNik) {
              continue;
            }
          }

          bool isRelevant = false;
          for (final kw in frontCardExclusiveKeywords) {
            if (blockText.contains(kw)) {
              isRelevant = true;
              break;
            }
          }
          if (!isRelevant) {
            for (final line in block.lines) {
              if (line.text.filterNumbersOnly().length >= 8) {
                isRelevant = true;
                break;
              }
            }
          }

          if (isRelevant) {
            for (final line in block.lines) {
              if (line.cornerPoints.isNotEmpty) {
                for (final p in line.cornerPoints) {
                  updateUV(p.x.toDouble(), p.y.toDouble());
                }
              } else {
                final r = line.boundingBox;
                updateUV(r.left, r.top);
                updateUV(r.right, r.top);
                updateUV(r.right, r.bottom);
                updateUV(r.left, r.bottom);
              }
            }
          }
        }

        if (minU < maxU && minV < maxV) {
          // Include nearby text (e.g. signature, date) strictly within the single front card area in (u, v) space
          final double marginV = nikHeight > 0 ? nikHeight * 2.0 : 40.0;
          final double marginURight = nikHeight > 0 ? nikHeight * 12.0 : 300.0;

          for (final block in recognizedText.blocks) {
            final blockText = block.text.toUpperCase();
            if (blockText.contains('KARTU TANDA PENDUDUK') &&
                !blockText.contains('NIK')) {
              continue;
            }

            final r = block.boundingBox;
            final double cu =
                (r.left + r.width / 2) * cosT + (r.top + r.height / 2) * sinT;
            final double cv =
                -(r.left + r.width / 2) * sinT + (r.top + r.height / 2) * cosT;
            if (cv >= minV - marginV &&
                cv <= maxV + marginV &&
                cu >= minU - marginV &&
                cu <= maxU + marginURight) {
              for (final line in block.lines) {
                if (line.cornerPoints.isNotEmpty) {
                  for (final p in line.cornerPoints) {
                    updateUV(p.x.toDouble(), p.y.toDouble());
                  }
                }
              }
            }
          }

          final double textHeight = maxV - minV;
          if (textHeight >= 35) {
            // Standard ID-1 KTP card: text spans ~84.7% of card height
            double cardHeight = textHeight * 1.186;
            double cardWidth = cardHeight * 1.5858;
            final double cardULeft = minU - (cardWidth * 0.047);
            final double cardVTop = minV - (textHeight * 0.077);

            // If signature/photo text on the right extends further within front card, accommodate it
            if (maxU > cardULeft + (cardWidth * 0.94)) {
              final double extendedWidth = (maxU - cardULeft) / 0.95;
              // Guard against abnormal ballooning
              if (extendedWidth <= cardWidth * 1.25) {
                cardWidth = extendedWidth;
                cardHeight = cardWidth / 1.5858;
              }
            }

            final double cardUCenter = cardULeft + (cardWidth / 2.0);
            final double cardVCenter = cardVTop + (cardHeight / 2.0);

            // Back-project card center into original image coordinates (x, y)
            final double cardCenterX = cardUCenter * cosT - cardVCenter * sinT;
            final double cardCenterY = cardUCenter * sinT + cardVCenter * cosT;

            final tightCrop = await cropAndDeskewImage(
              imageFile,
              Rect.fromCenter(
                center: Offset(cardCenterX, cardCenterY),
                width: cardWidth,
                height: cardHeight,
              ),
              angleDegrees: tiltAngle,
            );
            if (tightCrop != null) {
              return tightCrop;
            }
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('Text-guided card detection error, fallback to TFLite: $e');
      }
    }

    // 2. Fallback to TFLite Object Detection
    final modelPath = await getAssetPath(
        'packages/smart_id_extractor/assets/custom_models/object_labeler.tflite');

    final options = LocalObjectDetectorOptions(
      mode: DetectionMode.single,
      modelPath: modelPath,
      classifyObjects: true,
      multipleObjects: true,
    );

    final ObjectDetector detector = ObjectDetector(options: options);
    final InputImage inputImage = InputImage.fromFile(imageFile);
    final result = await detector.processImage(inputImage);

    File? imageCropped;

    // Iterate over detected objects to find the KTP.
    for (final object in result) {
      if (kDebugMode) {
        print('Object found: ${object.labels.map((e) => e.text)}');
      }
      if (object.labels.firstOrNull?.text == "Driver's license") {
        // Crop the image to the detected KTP area.
        imageCropped = await cropImage(File(inputImage.filePath!), object);
        break;
      }
    }

    await detector.close();
    return imageCropped;
  }

  /// Extracts/crops the profile photo area from a KTP image.
  ///
  /// Useful for populating the user's account profile picture from their e-KTP.
  /// [ktpImageFile]: Either the cropped KTP image or the full captured KTP image.
  static Future<File?> cropKtpPhotoFile(File ktpImageFile) async {
    return cropKtpPhoto(ktpImageFile);
  }

  /// Extracts KTP information from the provided image file.
  ///
  /// This method performs text recognition on the image to extract
  /// various fields from the KTP, such as NIK, name, birth date, etc.
  ///
  /// [imageFile]: The image file of the KTP.
  static Future<KtpModel> extractKtp(File imageFile) async {
    final RecognizedText recognizedText = await recognizeFile(imageFile);
    return extractFromOcr(recognizedText);
  }

  /// True when [candidate] should replace [current] as the NIK.
  static bool _preferNik(String? current, String candidate) =>
      current == null || (!current.isPlausibleNik && candidate.isPlausibleNik);

  static bool _isInvalidCityValue(String? value) {
    if (value == null || value.trim().isEmpty) return true;
    final upper = value.toUpperCase().trim();
    if (upper.contains('PROVINSI') || upper == 'JAKARTA') {
      return true;
    }
    return KtpRegionData.provinces.values.contains(upper);
  }

  static String? _extractCityCandidate(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();

    if (RegExp(
      r'\b(provinsi|nik|nama|tempat|lahir|tgl|jenis|kelamin|alamat|rt\s*/?\s*rw|rtrw|kel\s*/?\s*desa|kelurahan|kecamatan|kecamalan|agama|status|perkawinan|pekerjaan|pekeriaan|kewarganegaraan|kewarga|berlaku|darah|seumur|gol)\b',
    ).hasMatch(lower)) {
      return null;
    }
    if (RegExp(r'\d{2}[\-\/\.]\d{2}[\-\/\.]\d{4}').hasMatch(trimmed)) {
      return null;
    }

    String cleaned =
        trimmed.removeKtpLabelPrefix().cleanKtpValue().toUpperCase().trim();
    if (cleaned.isEmpty || _isInvalidCityValue(cleaned)) return null;

    cleaned = cleaned
        .replaceFirst(RegExp(r'^K[0O]TA\b'), 'KOTA')
        .replaceFirst(
          RegExp(r'^(?:KABUPAIEN|KABUPATN|KABUPA1EN|KABUPATFN|KAB\.?)\s+'),
          'KABUPATEN ',
        )
        .trim();

    if (_isInvalidCityValue(cleaned)) return null;

    final isExplicitRegency = RegExp(
      r'^(?:KOTA(?:\s+ADM\.?|\s+ADMINISTRASI)?|KABUPATEN)\s+[A-Z]',
    ).hasMatch(cleaned);
    final isJakartaMunicipality = RegExp(
      r'^(?:(?:KOTA(?:\s+ADM\.?|\s+ADMINISTRASI)?\s+)?JAKARTA\s+(?:PUSAT|UTARA|BARAT|SELATAN|TIMUR)|KEPULAUAN\s+SERIBU)$',
    ).hasMatch(cleaned);

    if (isExplicitRegency || isJakartaMunicipality) {
      return cleaned;
    }
    return null;
  }

  static String? _normalizeNationality(String raw) {
    final cleaned =
        raw.removeKtpLabelPrefix().cleanKtpValue().toUpperCase().trim();
    if (cleaned.isEmpty) return null;

    final compact = cleaned.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compact == 'WNI' ||
        compact == 'WNE' ||
        compact == 'WN1' ||
        compact == 'WNL' ||
        compact == 'INDONESIA') {
      return 'WNI';
    }
    if (compact == 'WNA' || compact == 'WN4') {
      return 'WNA';
    }
    return cleaned.correctWord(_expectedWords[_nationalityKey]!);
  }

  static String? _normalizeValidUntil(String raw) {
    final cleaned =
        raw.removeKtpLabelPrefix().cleanKtpValue().toUpperCase().trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.contains('SEUMUR')) return 'SEUMUR HIDUP';

    final normalizedDate = cleaned.replaceAllMapped(
      RegExp(r'(\d{1,2})\s*[\-\/\.]\s*(\d{1,2})\s*[\-\/\.]\s*(\d{4})'),
      (m) => '${m.group(1)!.padLeft(2, '0')}-${m.group(2)!.padLeft(2, '0')}-${m.group(3)}',
    );
    if (RegExp(r'\d{2}-\d{2}-\d{4}').hasMatch(normalizedDate)) {
      return normalizedDate;
    }
    return null;
  }

  static bool _isValidRtRwPart(String? value) {
    if (value == null || value.isEmpty) return false;
    final parsed = int.tryParse(value);
    return parsed != null && parsed > 0;
  }

  /// Extracts KTP information from recognized text.
  ///
  /// This method parses the recognized text from OCR to extract
  /// KTP fields and returns a [KtpModel] containing the extracted data.
  ///
  /// [recognizedText]: The recognized text from OCR.
  static KtpModel extractFromOcr(RecognizedText recognizedText) {
    String? nik;
    String? name;
    String? placeBirth;
    String? birthDay;
    String? gender;
    String? address;
    String? rt;
    String? rw;
    String? subDistrict;
    String? district;
    String? province;
    String? city;
    String? religion;
    String? marital;
    String? occupation;
    String? nationality;
    String? validUntil;
    String? bloodType;

    if (kDebugMode) {
      print('Result text: ${recognizedText.text}');
    }

    // Iterate over text blocks and lines to extract information.
    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final String text = line.text;
        final String lowerText = text.toLowerCase();

        // Extract Province.
        if (province == null && lowerText.contains('provinsi')) {
          final lineText = recognizedText.findKtpFieldValue(line, 'provinsi') ??
              recognizedText.findAndClean(line, 'provinsi');
          if (lineText != null && lineText.isNotEmpty) {
            String p = lineText.removeKtpLabelPrefix().cleanKtpValue();
            p = p.replaceFirst(
                RegExp(r'^provinsi\s*', caseSensitive: false), '');
            province = p.toUpperCase().trim();
          }
          if (kDebugMode) {
            print('Text: $text');
            print('Line Text: $lineText');
          }
        }

        // Extract City.
        if (city == null) {
          final cityCandidate = _extractCityCandidate(text);
          if (cityCandidate != null) {
            city = cityCandidate;
            if (kDebugMode) {
              print('City extracted: $city from $text');
            }
          }
        }

        // Extract NIK (Identity Number).
        final candidate = text.toNikCandidate();
        if (candidate != null && _preferNik(nik, candidate)) {
          nik = candidate;
        } else if (lowerText.contains('nik')) {
          final lineText = recognizedText.findKtpFieldValue(line, 'NIK') ??
              recognizedText.findAndClean(line, 'NIK');
          final extractedNik = lineText?.toNikCandidate() ??
              lineText?.filterNumbersOnly().removeAlphabet();
          if (extractedNik != null &&
              extractedNik.length == 16 &&
              _preferNik(nik, extractedNik)) {
            nik = extractedNik;
          }
        }

        // Extract Name.
        if (name == null && lowerText.contains('nama')) {
          final lineText = recognizedText.findKtpFieldValue(line, 'nama') ??
              recognizedText.findAndClean(line, 'nama') ??
              text.cleanse('nama');
          final cleanedName = lineText.cleanKtpName();
          if (cleanedName.isNotEmpty) {
            name = cleanedName;
          }
          if (kDebugMode) {
            print('Text: $text');
            print('Name Candidate: $name');
          }
        }

        // Extract Place and Date of Birth.
        if ((placeBirth == null || birthDay == null) &&
            (lowerText.contains('tempat') ||
                lowerText.contains('lahir') ||
                lowerText.contains('tgl'))) {
          String lineText =
              (recognizedText.findKtpFieldValue(line, 'tempat/tgl lahir') ??
                      recognizedText.findKtpFieldValue(line, 'tempattgl lahir') ??
                      recognizedText.findAndClean(line, 'tempat/tgl lahir') ??
                      recognizedText.findAndClean(line, 'tempattgl lahir') ??
                      recognizedText.findAndClean(line, 'tempat/tgl') ??
                      recognizedText.findAndClean(line, 'tempat tgl lahir') ??
                      recognizedText.findAndClean(line, 'tempat lahir') ??
                      text)
                  .removeKtpLabelPrefix()
                  .cleanKtpValue();

          final dateCandidate =
              lineText.toBirthDateCandidate() ?? text.toBirthDateCandidate();
          if (dateCandidate != null) {
            birthDay ??= dateCandidate;
          }

          String rawPlace = lineText;
          if (dateCandidate != null) {
            rawPlace = rawPlace
                .replaceAll(RegExp(r'\d{1,2}[\-\/\.]\d{1,2}[\-\/\.]\d{4}'), '')
                .replaceAll(',', '')
                .trim();
          } else {
            final List<String> splitBirth = rawPlace.split(',');
            if (splitBirth.isNotEmpty) {
              rawPlace = splitBirth[0];
              if (splitBirth.length > 1) {
                birthDay ??= splitBirth[1].toBirthDateCandidate();
              }
            }
          }

          // Bersihkan sisa-sisa label OCR typo seperti "/TAL LAHIR", "VTAL LAHIR", "GL LAHIR", "QL LAHIRP", "TGL LAHIR", "LAHIR"
          rawPlace = rawPlace
              .replaceFirst(
                  RegExp(
                      r'^[\/\\\:\s\.\-]*(vtal|vial|vital|tal|tgilahir|tglahir|qgl|qil|ql|igl|gl|tgl|tgi|tempat|lahir|tgllahir|tempat\/tgl)+[\s\.\:\/\-–]*(lahir[pP\:\.\-\s]*)?[\s\.\:\/\-–pP]*',
                      caseSensitive: false),
                  '')
              .trim();
          // Tangani jika kata 'lahir', 'tgilahir', atau 'lahil' masih menempel di awal kata tempat lahir (misal: "LAHIRJAKARTA")
          rawPlace = rawPlace
              .replaceFirst(
                  RegExp(r'^(tgilahir|tglahir|lahil|lahir)[pP\s\.\:]*',
                      caseSensitive: false),
                  '')
              .trim();

          // Validasi agar bukan hanya sisa kata "LAHIR" atau "TAL LAHIR"
          final cleanCandidate = rawPlace.cleanKtpValue().toUpperCase();
          if (cleanCandidate.isNotEmpty &&
              cleanCandidate != 'LAHIR' &&
              !cleanCandidate.contains('TAL LAHIR') &&
              !cleanCandidate.contains('VTAL LAHIR') &&
              cleanCandidate != 'GL' &&
              cleanCandidate != 'IGL' &&
              cleanCandidate != 'TGL') {
            placeBirth = cleanCandidate;
          }

          if (kDebugMode) {
            print('Birth info place: $placeBirth, date: $birthDay');
          }
        }

        // Extract Gender & Golongan Darah.
        if (lowerText.contains('jenis kelamin') ||
            (lowerText.contains('jenis') && lowerText.contains('kelamin')) ||
            lowerText.contains('laki') ||
            lowerText.contains('perempuan') ||
            lowerText.contains('gol. darah') ||
            lowerText.contains('gol darah') ||
            lowerText.contains('darah')) {
          // 1. Ekstraksi Golongan Darah jika ada di baris ini
          if (lowerText.contains('gol') || lowerText.contains('darah')) {
            final bloodMatch = RegExp(
              r'(?:gol\.?\s*darah|darah)\s*[:\s\-]*([a-zA-Z0-9\+\-]+)',
              caseSensitive: false,
            ).firstMatch(text);
            if (bloodMatch != null) {
              String rawBlood = bloodMatch.group(1)?.trim().toUpperCase() ?? '';
              if (rawBlood.contains('AB')) {
                bloodType = 'AB';
              } else if (rawBlood.contains('A')) {
                bloodType = 'A';
              } else if (rawBlood.contains('B')) {
                bloodType = 'B';
              } else if (rawBlood.contains('O') || rawBlood.contains('0')) {
                bloodType = 'O';
              } else if (rawBlood == '-' || rawBlood.contains('TIDAK')) {
                bloodType = 'N/A';
              }
            }
          }

          if (gender == null) {
            String? lineText =
                recognizedText.findKtpFieldValue(line, 'jenis kelamin') ??
                    recognizedText.findAndClean(line, 'jenis kelamin') ??
                    text;

            lineText = lineText
                .split(RegExp(r'gol\.?\s*darah', caseSensitive: false))
                .first
                .cleanKtpValue();

            final upperGender = lineText.toUpperCase();
            if (upperGender.contains('LAKI') ||
                upperGender.contains('LAK-LAKI') ||
                upperGender.contains('LAKIHLAKI') ||
                upperGender.contains('LAKHLAK') ||
                upperGender.contains('HAKEAK')) {
              gender = 'LAKI-LAKI';
            } else if (upperGender.contains('PEREMPUAN') ||
                upperGender.contains('REMPUAN')) {
              gender = 'PEREMPUAN';
            } else {
              gender = lineText.correctWord(_expectedWords[_genderKey]!);
            }

            if (kDebugMode) {
              print('Gender Line Text: $lineText -> $gender');
            }
          }
        }

        // Extract Address.
        if (address == null &&
            (lowerText.startsWith('alamat') ||
                lowerText.contains('alamat') ||
                lowerText.startsWith('alamal') ||
                lowerText.startsWith('ala'))) {
          final lineText = recognizedText.findKtpFieldValue(line, 'alamat') ??
              recognizedText.findAndClean(line, 'alamat') ??
              text.cleanse('alamat');
          String cleaned = lineText.removeKtpLabelPrefix().cleanKtpValue();
          // Hapus sisa kata "alamat" atau typo "ala " di awal jika masih tertinggal
          cleaned = cleaned
              .replaceFirst(
                  RegExp(r'^(alamat|alamal|ala)[\s\:\.\=]*',
                      caseSensitive: false),
                  '')
              .trim();
          if (cleaned.isNotEmpty &&
              !cleaned.toLowerCase().startsWith('alamat') &&
              cleaned.length >= 3) {
            address = cleaned;
          }
          if (kDebugMode) {
            print('Address text: $text');
            print('Address extracted: $address');
          }
        }

        // Extract RT/RW.
        if ((rt == null || rw == null) &&
            ((lowerText.contains('rt') &&
                    (lowerText.contains('rw') || lowerText.contains('bw'))) ||
                lowerText.contains('rtbw') ||
                lowerText.contains('rtrw') ||
                lowerText.contains('rt/rw'))) {
          String? lineText = recognizedText.findKtpFieldValue(line, 'RT/RW') ??
              recognizedText.findKtpFieldValue(line, 'RTRW') ??
              recognizedText.findKtpFieldValue(line, 'RTBW') ??
              recognizedText.findAndClean(line, 'RTRW') ??
              recognizedText.findAndClean(line, 'RT/RW') ??
              recognizedText.findAndClean(line, 'RTBW') ??
              text;

          final candidate =
              lineText.parseRtRwCandidate() ?? text.parseRtRwCandidate();
          if (candidate != null) {
            rt = candidate['rt'];
            rw = candidate['rw'];
          } else {
            final partial =
                lineText.parseRtRwPartial() ?? text.parseRtRwPartial();
            if (partial != null) {
              rt ??= partial['rt'];
              if (_isValidRtRwPart(partial['rw'])) {
                rw ??= partial['rw'];
              }
            }
          }
          if (kDebugMode) {
            print('RT/RW extracted: $rt / $rw from $lineText');
          }
        }

        // Extract Sub-District (Kel/Desa).
        if (subDistrict == null &&
            (lowerText.contains('desa') ||
                lowerText.contains('kel') ||
                lowerText.contains('kel/desa') ||
                lowerText.contains('kelurahan') ||
                lowerText.contains('kevdesa') ||
                lowerText.contains('kev/desa'))) {
          if (!lowerText.contains('kelamin')) {
            final lineText =
                recognizedText.findKtpFieldValue(line, 'kel/desa') ??
                    recognizedText.findKtpFieldValue(line, 'kelurahan') ??
                    recognizedText.findKtpFieldValue(line, 'kevdesa') ??
                    recognizedText.findKtpFieldValue(line, 'kev/desa') ??
                    recognizedText.findAndClean(line, 'kel/desa') ??
                    recognizedText.findAndClean(line, 'keldesa') ??
                    recognizedText.findAndClean(line, 'kevdesa') ??
                    recognizedText.findAndClean(line, 'desa');

            if (lineText != null) {
              String cleanedSub =
                  lineText.removeKtpLabelPrefix().cleanKtpValue();
              // Hapus variasi awalan kel/desa/kev/kevdesa jika menempel
              cleanedSub = cleanedSub
                  .replaceFirst(
                      RegExp(
                          r'^(kel\/desa|keldesa|kev\/desa|kevdesa|kelurahan|desa|kel|kev)[\s\:\.\=]*',
                          caseSensitive: false),
                      '')
                  .trim();

              // Jika huruf pertama adalah 'I' akibat noise garis vertikal sebelum kata (misal 'IEPUS' -> 'TEPUS' jika mirip dengan district)
              if (district != null &&
                  cleanedSub.startsWith('I') &&
                  cleanedSub.length == district.length &&
                  district.startsWith('T') &&
                  cleanedSub.substring(1).toUpperCase() ==
                      district.substring(1).toUpperCase()) {
                cleanedSub = district;
              }



              final upperSub = cleanedSub
                  .toUpperCase()
                  .replaceAll('-', '')
                  .replaceAll(' ', '');
              if (cleanedSub.length >= 3 &&
                  !upperSub.contains('LAKILAKI') &&
                  !upperSub.contains('PEREMPUAN') &&
                  !cleanedSub.toLowerCase().startsWith('kel') &&
                  !cleanedSub.toLowerCase().startsWith('kev') &&
                  !cleanedSub.toLowerCase().startsWith('desa')) {
                subDistrict = cleanedSub.toUpperCase();
              }
            }
            if (kDebugMode) {
              print('SubDistrict extracted: $subDistrict from $lineText');
            }
          }
        }

        // Extract District (Kecamatan).
        if (district == null &&
            (lowerText.contains('kecamatan') ||
                lowerText.contains('kecamalan') ||
                lowerText.trim().startsWith('kec.') ||
                lowerText.trim().startsWith('kec '))) {
          final lineText =
              recognizedText.findKtpFieldValue(line, 'kecamatan') ??
                  recognizedText.findAndClean(line, 'kecamatan') ??
                  recognizedText.findAndClean(line, 'kecamalan') ??
                  recognizedText.findAndClean(line, 'kec.') ??
                  text.cleanse('kecamatan');

          String cleanedDistrict =
              lineText.removeKtpLabelPrefix().cleanKtpValue();
          // Tangani jika label "KECAMATAN" atau typo "KECAMALAN" menempel dengan nilai kata di depannya
          cleanedDistrict = cleanedDistrict.replaceFirst(
              RegExp(r'^(kecamatan|kecamalan|kec)[\s\.\:\=]*',
                  caseSensitive: false),
              '');
          if (cleanedDistrict.isNotEmpty &&
              cleanedDistrict.toLowerCase() != 'kecamatan' &&
              cleanedDistrict.toLowerCase() != 'kecamalan') {
            district = cleanedDistrict.toUpperCase();
          }
          if (kDebugMode) {
            print('District extracted: $district from $lineText');
          }
        }

        // Extract Religion.
        if (religion == null &&
            (lowerText.contains('agama') || lowerText.contains('gama'))) {
          final lineText = recognizedText.findKtpFieldValue(line, 'agama') ??
              recognizedText.findAndClean(line, 'agama');
          if (lineText != null) {
            religion = lineText
                .removeKtpLabelPrefix()
                .cleanKtpValue()
                .correctWord(_expectedWords[_religionKey]!);
          }
          if (kDebugMode) {
            print('Religion extracted: $religion from $lineText');
          }
        }

        // Extract Marital Status.
        if (marital == null &&
            (lowerText.contains('perkawinan') ||
                lowerText.contains('status'))) {
          final lineText =
              recognizedText.findKtpFieldValue(line, 'status perkawinan') ??
                  recognizedText.findAndClean(line, 'status perkawinan') ??
                  recognizedText.findAndClean(line, 'perkawinan') ??
                  text;
          final cleaned =
              lineText.removeKtpLabelPrefix().cleanKtpValue().toUpperCase();
          if (cleaned.contains('BELUM KAWIN') ||
              cleaned.contains('BELUMKAWIN') ||
              cleaned.contains('BELUM')) {
            marital = 'BELUM KAWIN';
          } else if (cleaned.contains('CERAI MATI')) {
            marital = 'CERAI MATI';
          } else if (cleaned.contains('CERAI HIDUP')) {
            marital = 'CERAI HIDUP';
          } else if (cleaned.contains('KAWIN')) {
            marital = 'KAWIN';
          } else {
            marital = lineText
                .removeKtpLabelPrefix()
                .cleanKtpValue()
                .correctWord(_expectedWords[_maritalKey]!);
          }
          if (kDebugMode) {
            print('Marital extracted: $marital from $lineText');
          }
        }

        // Extract Occupation.
        if (occupation == null &&
            (lowerText.contains('pekerjaan') ||
                lowerText.contains('pekeriaan') ||
                lowerText.contains('kerjaan'))) {
          final lineText =
              recognizedText.findKtpFieldValue(line, 'pekerjaan') ??
                  recognizedText.findAndClean(line, 'pekerjaan') ??
                  recognizedText.findAndClean(line, 'pekeriaan') ??
                  recognizedText.findAndClean(line, 'kerjaan');
          if (lineText != null) {
            String occ =
                lineText.removeKtpLabelPrefix().cleanKtpValue().toUpperCase();
            // Pekerjaan tidak boleh berformat tanggal atau kata administratif
            if (!occ.contains('KABUPATEN') &&
                !occ.contains('PROVINSI') &&
                !occ.contains('KOTA') &&
                (city == null || !occ.contains(city)) &&
                !RegExp(r'\d{2}[\-\/]\d{2}[\-\/]\d{4}').hasMatch(occ)) {
              if (occ.startsWith('AJAR/MAHASISWA') ||
                  occ.contains('MAHASISWA') ||
                  occ.contains('PELAJAR')) {
                occ = 'PELAJAR/MAHASISWA';
              }
              if (occ.isNotEmpty) {
                occupation = occ;
              }
            }
          }
          if (kDebugMode) {
            print('Occupation extracted: $occupation from $lineText');
          }
        }

        // Extract Nationality.
        if (nationality == null &&
            (lowerText.contains('kewarganegaraan') ||
                lowerText.contains('kewarga') ||
                lowerText.contains('warganegara'))) {
          final lineText =
              recognizedText.findKtpFieldValue(line, 'kewarganegaraan') ??
                  recognizedText.findAndClean(line, 'kewarganegaraan') ??
                  recognizedText.findAndClean(line, 'kewarga');
          if (lineText != null) {
            nationality = _normalizeNationality(lineText);
          }
          if (kDebugMode) {
            print('Nationality extracted: $nationality from $lineText');
          }
        }

        // Extract Valid Until date.
        if (validUntil == null &&
            (lowerText.contains('berlaku') || lowerText.contains('hingga'))) {
          final lineText =
              recognizedText.findKtpFieldValue(line, 'berlaku hingga') ??
                  recognizedText.findAndClean(line, 'berlaku hingga') ??
                  recognizedText.findAndClean(line, 'berlaku');
          if (lineText != null) {
            validUntil = _normalizeValidUntil(lineText);
          }
          if (kDebugMode) {
            print('ValidUntil extracted: $validUntil from $lineText');
          }
        }
      }
    }

    // Heuristic fallbacks if label detection missed values present in the text
    if (validUntil == null || validUntil.isEmpty) {
      if (recognizedText.text.toUpperCase().contains('SEUMUR HIDUP') ||
          recognizedText.text.toUpperCase().contains('SEUMUR')) {
        validUntil = 'SEUMUR HIDUP';
      }
    }

    if (nationality == null || nationality.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      if (upperText.contains('WNI') ||
          upperText.contains('INDONESIA') ||
          RegExp(r'\b(WNE|WN1|WNL)\b').hasMatch(upperText)) {
        nationality = 'WNI';
      } else if (upperText.contains('WNA')) {
        nationality = 'WNA';
      }
    }

    // A valid NIK encodes birth date and gender; trust it as fallback over fuzzy text guesses.
    final String? validNik = (nik?.isPlausibleNik ?? false) ? nik : null;
    if (validNik != null) {
      final int nikDay = int.parse(validNik.substring(6, 8));
      if (gender == null || gender.isEmpty) {
        gender = nikDay > 40 ? 'PEREMPUAN' : 'LAKI-LAKI';
      }
      if (birthDay == null || birthDay.isEmpty) {
        final int yy = int.parse(validNik.substring(10, 12));
        final int century = 2000 + yy > DateTime.now().year ? 1900 : 2000;
        birthDay = '${(nikDay % 40).toString().padLeft(2, '0')}-'
            '${validNik.substring(8, 10)}-${century + yy}';
      }
    }

    if (gender == null || gender.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      if (upperText.contains('LAKI-LAKI') ||
          upperText.contains('LAKI - LAKI') ||
          upperText.contains('LAKI') ||
          upperText.contains('LAK-LAKI') ||
          upperText.contains('LAKHLAK') ||
          upperText.contains('HAKEAK')) {
        gender = 'LAKI-LAKI';
      } else if (upperText.contains('PEREMPUAN') ||
          upperText.contains('REMPUAN')) {
        gender = 'PEREMPUAN';
      }
    }

    if (religion == null || religion.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      for (final rel in _expectedWords[_religionKey]!) {
        if (upperText.contains(rel)) {
          religion = rel;
          break;
        }
      }
      if (religion == null) {
        // Deteksi typo OCR umum untuk agama
        if (RegExp(r'\b(1SLAM|ISTAM|SLAM|SEAM|ŞEAM|ISLA)\b')
                .hasMatch(upperText) ||
            upperText.contains('1SLAM') ||
            upperText.contains('ISTAME') ||
            upperText.contains('ŞEAM') ||
            upperText.contains('1SAM')) {
          religion = 'ISLAM';
        } else if (upperText.contains('KRIS') || upperText.contains('TEN')) {
          religion = 'KRISTEN';
        } else if (upperText.contains('KAT') || upperText.contains('TOLIK')) {
          religion = 'KATOLIK';
        } else if (upperText.contains('HIN') || upperText.contains('NDU')) {
          religion = 'HINDU';
        } else if (upperText.contains('BUD') || upperText.contains('DDHA')) {
          religion = 'BUDDHA';
        }
      }
    }

    if (occupation == null || occupation.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      const commonOccupations = [
        'BELUM/TIDAK BEKERJA',
        'MENGURUS RUMAH TANGGA',
        'PELAJAR/MAHASISWA',
        'PEGAWAI NEGERI SIPIL',
        'TENTARA NASIONAL INDONESIA',
        'KEPOLISIAN RI',
        'PERDAGANGAN',
        'PETANI/PEKEBUN',
        'PETERNAK',
        'NELAYAN/PERIKANAN',
        'INDUSTRI',
        'KONSTRUKSI',
        'TRANSPORTASI',
        'KARYAWAN SWASTA',
        'KARYAWAN BUMN',
        'KARYAWAN BUMD',
        'KARYAWAN HONORER',
        'BURUH HARIAN LEPAS',
        'BURUH TANI/PERKEBUNAN',
        'BURUH NELAYAN/PERIKANAN',
        'BURUH PETERNAKAN',
        'PEMBANTU RUMAH TANGGA',
        'TUKANG CUKUR',
        'TUKANG LISTRIK',
        'TUKANG BATU',
        'TUKANG KAYU',
        'TUKANG LAS/PANDAI BESI',
        'TUKANG JAHIT',
        'TUKANG GIGI',
        'PENATA RIAS',
        'PENATA BUSANA',
        'PENATA RAMBUT',
        'MEKANIK',
        'SENIMAN',
        'TABIB',
        'PARAJI',
        'PERANCANG BUSANA',
        'PENTERJEMAH',
        'IMAM MASJID',
        'PENDETA',
        'PASTOR',
        'WARTAWAN',
        'USTADZ/MUBALIGH',
        'JURU MASAK',
        'PROMOTOR ACARA',
        'ANGGOTA DPR-RI',
        'ANGGOTA DPD',
        'ANGGOTA BPK',
        'PRESIDEN',
        'WAKIL PRESIDEN',
        'ANGGOTA MAHKAMAH KONSTITUSI',
        'ANGGOTA KABINET/MENTERI',
        'DUTA BESAR',
        'GUBERNUR',
        'WAKIL GUBERNUR',
        'BUPATI',
        'WAKIL BUPATI',
        'WALIKOTA',
        'WAKIL WALIKOTA',
        'ANGGOTA DPRD PROVINSI',
        'ANGGOTA DPRD KABUPATEN/KOTA',
        'DOSEN',
        'GURU',
        'PILOT',
        'PENGACARA',
        'NOTARIS',
        'ARSITEK',
        'AKUNTAN',
        'KONSULTAN',
        'DOKTER',
        'BIDAN',
        'PERAWAT',
        'APOTEKER',
        'PSIKIATER/PSIKOLOG',
        'PENYIAR TELEVISI',
        'PENYIAR RADIO',
        'PELAUT',
        'PENELITI',
        'SOPIR',
        'PIALANG',
        'PARANORMAL',
        'PEDAGANG',
        'PERANGKAT DESA',
        'KEPALA DESA',
        'BIARAWATI',
        'WIRASWASTA',
      ];
      for (final occ in commonOccupations) {
        if (upperText.contains(occ)) {
          occupation = occ;
          break;
        }
      }
      if (occupation == null) {
        if (upperText.contains('PELAJAR') ||
            upperText.contains('MAHASISWA') ||
            upperText.contains('PELA') ||
            upperText.contains('LAJAR')) {
          occupation = 'PELAJAR/MAHASISWA';
        } else if (upperText.contains('WIRASWASTA')) {
          occupation = 'WIRASWASTA';
        } else if (upperText.contains('KARYAWAN')) {
          occupation = 'KARYAWAN SWASTA';
        }
      }
    }



    if (marital == null || marital.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      if (upperText.contains('BELUM KAWIN') ||
          upperText.contains('BELUMKAWIN') ||
          upperText.contains('BELUM KAW') ||
          upperText.contains('BELUM')) {
        marital = 'BELUM KAWIN';
      } else if (upperText.contains('CERAI MATI')) {
        marital = 'CERAI MATI';
      } else if (upperText.contains('CERAI HIDUP')) {
        marital = 'CERAI HIDUP';
      } else if (upperText.contains('KAWIN')) {
        marital = 'KAWIN';
      }
    }

    // Post-processing fallback:
    // 0. Fallback NIK scanning across all lines jika belum tertangkap
    if (nik == null || nik.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final cand = line.text.toNikCandidate();
          if (cand != null) {
            nik = cand;
            break;
          }
        }
        if (nik != null) break;
      }

      // Jika masih null, fallback scanning baris yang memiliki 16 digit menggunakan filterNumbersOnly legacy
      if (nik == null || nik.isEmpty) {
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            final digits = line.text.filterNumbersOnly();
            if (digits.length == 16) {
              nik = digits;
              break;
            }
          }
          if (nik != null) break;
        }
      }
    }

    // 1. Fallback Tanggal Lahir jika belum tertangkap
    if (birthDay == null || birthDay.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final candidate = line.text.toBirthDateCandidate();
          if (candidate != null) {
            birthDay = candidate;
            break;
          }
        }
        if (birthDay != null) break;
      }
    }

    // 2. Fallback Jenis Kelamin jika belum tertangkap
    if (gender == null || gender.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      if (upperText.contains('LAKI') || upperText.contains('LAK-LAKI')) {
        gender = 'LAKI-LAKI';
      } else if (upperText.contains('PEREMPUAN') ||
          upperText.contains('REMPUAN')) {
        gender = 'PEREMPUAN';
      }
    }

    // 2.5 Fallback Nama jika masih null
    if (name == null || name.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final uLine = line.text.toUpperCase().trim();
          if (uLine.startsWith('NAMA') || uLine.contains('NAMA')) {
            final cleaned = recognizedText.findKtpFieldValue(line, 'nama') ??
                recognizedText.findAndClean(line, 'nama') ??
                line.text.cleanse('nama');
            final cand = cleaned.cleanKtpName();
            if (cand.isNotEmpty && cand != 'NAMA') {
              name = cand;
              break;
            }
          }
        }
        if (name != null) break;
      }
    }

    // 3. Fallback Sub-District (Kel/Desa) dan District (Kecamatan)
    final upperAll = recognizedText.text.toUpperCase();
    if (subDistrict != null && subDistrict.length >= 4) {
      // Recover missing first char on district (misal 'EPUS' ketika kelurahan 'TEPUS')
      if (district != null &&
          district.length >= 3 &&
          subDistrict.length == district.length + 1 &&
          subDistrict.endsWith(district)) {
        district = subDistrict;
      }
    }
    if (district != null) {
      // Jika subDistrict diawali noise 'I' padahal cocok dengan district (contoh 'IEPUS' vs 'TEPUS')
      if (subDistrict != null &&
          subDistrict.startsWith('I') &&
          district.startsWith('T') &&
          subDistrict.substring(1) == district.substring(1)) {
        subDistrict = district;
      }

      if (subDistrict == null || subDistrict.isEmpty) {
        // Cek apakah nama kecamatan muncul berulang di teks (seperti Kelurahan X, Kecamatan X)
        final matches =
            RegExp('\\b${RegExp.escape(district)}\\b').allMatches(upperAll);
        if (matches.length >= 2) {
          subDistrict = district;
        }
      }
    }

    // 4. Fallback RT/RW dan Alamat scanning jika masih kosong
    bool isNonRtRwLine(String lineText) {
      final upperLine = lineText.toUpperCase();
      if (RegExp(r'\d{1,2}[\-\/\.\s]+\d{1,3}[\-\/\.\s]+(?:19|20)\d{2}')
              .hasMatch(upperLine) ||
          RegExp(r'\b(?:19|20)\d{2}\b').hasMatch(upperLine) ||
          upperLine.toBirthDateCandidate() != null) {
        return true;
      }
      return RegExp(
        r'\b(TEMPAT|LAHIR|TGL|BERLAKU|NIK|NAMA|AGAMA|PEKERJAAN|STATUS|KEWARGA|PROVINSI|KABUPATEN|KOTA|JL\.?|JALAN|BLOK)\b',
      ).hasMatch(upperLine);
    }

    if (rt == null || rw == null) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (isNonRtRwLine(line.text)) continue;
          final cand = line.text.parseRtRwCandidate();
          if (cand != null) {
            rt = cand['rt'];
            rw = cand['rw'];
            break;
          }
        }
        if (rt != null && rw != null) break;
      }

      if (rt == null && rw == null) {
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            if (isNonRtRwLine(line.text)) continue;
            final partial = line.text.parseRtRwPartial();
            if (partial != null) {
              rt ??= partial['rt'];
              if (_isValidRtRwPart(partial['rw'])) {
                rw ??= partial['rw'];
              }
              break;
            }
          }
          if (rt != null || rw != null) break;
        }
      }
    }

    if (address == null || address.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final uLine = line.text.toUpperCase().trim();
          // Cek pola alamat umum (nama blok, jalan, dusun, kampung, dll)
          if (!uLine.startsWith('PROVINSI') &&
              !uLine.startsWith('KABUPATEN') &&
              !uLine.startsWith('KOTA') &&
              !uLine.startsWith('NIK') &&
              !uLine.startsWith('NAMA') &&
              !uLine.startsWith('TEMPAT') &&
              !uLine.startsWith('JENIS') &&
              !uLine.startsWith('AGAMA') &&
              !uLine.startsWith('STATUS') &&
              !uLine.startsWith('PEKERJAAN') &&
              !uLine.startsWith('KEWARGA') &&
              !uLine.startsWith('BERLAKU')) {
            if (uLine.contains('JL.') ||
                uLine.contains('JALAN') ||
                uLine.contains('DUSUN') ||
                uLine.contains('KAMPUNG') ||
                uLine.contains('BLOK') ||
                uLine.contains('GANG') ||
                RegExp(r'\b(DSN|KP|GG)\.?\b').hasMatch(uLine)) {
              final val = line.text.removeKtpLabelPrefix().cleanKtpValue();
              if (val.isNotEmpty && !val.toUpperCase().startsWith('ALAMAT')) {
                address = val;
                break;
              }
            }
          }
        }
        if (address != null) break;
      }
    }

    return _finalizeModel(
      nik: nik,
      name: name,
      birthDay: birthDay,
      placeBirth: placeBirth,
      gender: gender,
      address: address,
      rt: _isValidRtRwPart(rt) ? rt : null,
      rw: _isValidRtRwPart(rw) ? rw : null,
      subDistrict: subDistrict,
      district: district,
      province: province,
      city: _isInvalidCityValue(city) ? null : city,
      religion: religion,
      marital: marital,
      occupation: occupation,
      nationality: nationality,
      validUntil: validUntil,
      bloodType: bloodType,
      rawText: recognizedText.text,
    );
  }

  /// Merges [primary] (e.g. tight card crop) with [fallback] (e.g. full original capture)
  /// so clipped edge fields such as RW, nationality, or city header can be recovered
  /// without discarding valid fields already extracted from the primary pass.
  static int _modelQualityRank(KtpModel m) {
    int rank = (m.confidenceScore * 100).round();
    if (m.isDukcapilReady) rank += 200;
    if (m.nik != null && m.nik!.isPlausibleNik) {
      rank += 150;
      if (m.birthDay != null && m.birthDay!.isNotEmpty) {
        final int nikDay = int.parse(m.nik!.substring(6, 8));
        final int rawDay = nikDay > 40 ? nikDay - 40 : nikDay;
        final String expectedPrefix =
            '${rawDay.toString().padLeft(2, '0')}-${m.nik!.substring(8, 10)}';
        if (m.birthDay!.startsWith(expectedPrefix)) rank += 15;
      }
    }
    if (_isValidRtRwPart(m.rt) && _isValidRtRwPart(m.rw)) rank += 20;
    if (!_isInvalidCityValue(m.city)) rank += 15;
    if (_isReadableTextField(m.district, minLen: 3) &&
        _isReadableTextField(m.subDistrict, minLen: 3)) {
      rank += 12;
    }
    if (m.province != null &&
        KtpRegionData.provinces.values.contains(m.province!.toUpperCase().trim())) {
      rank += 10;
    }
    for (final v in [
      m.name,
      m.birthDay,
      m.placeBirth,
      m.gender,
      m.address,
      m.subDistrict,
      m.district,
      m.province,
      m.religion,
      m.marital,
      m.occupation,
      m.nationality,
      m.validUntil,
    ]) {
      if (v != null && v.trim().isNotEmpty) rank += 4;
    }
    return rank;
  }

  /// Selects the highest-quality [KtpModel] from [candidates] as primary and fills
  /// any missing fields from the remaining candidates.
  static KtpModel pickBestAndMerge(List<KtpModel> candidates) {
    if (candidates.isEmpty) return const KtpModel();
    final sorted = List<KtpModel>.from(candidates)
      ..sort((a, b) => _modelQualityRank(b).compareTo(_modelQualityRank(a)));
    var best = sorted.first;
    for (int i = 1; i < sorted.length; i++) {
      best = mergeModels(best, sorted[i]);
    }
    return best;
  }

    static KtpModel mergeModels(KtpModel primary, KtpModel fallback) {
    String? pickNonEmpty(String? a, String? b) {
      if (a != null && a.trim().isNotEmpty) return a;
      if (b != null && b.trim().isNotEmpty) return b;
      return null;
    }

    String? mergedNik = primary.nik;
    if (mergedNik == null ||
        (!mergedNik.isPlausibleNik &&
            fallback.nik != null &&
            fallback.nik!.isPlausibleNik)) {
      mergedNik = fallback.nik ?? mergedNik;
    }

    String? mergedCity;
    if (!_isInvalidCityValue(primary.city)) {
      mergedCity = primary.city;
    } else if (!_isInvalidCityValue(fallback.city)) {
      mergedCity = fallback.city;
    }

    String? mergedRt;
    String? mergedRw;
    final bool primaryHasFullRtRw =
        _isValidRtRwPart(primary.rt) && _isValidRtRwPart(primary.rw);
    final bool fallbackHasFullRtRw =
        _isValidRtRwPart(fallback.rt) && _isValidRtRwPart(fallback.rw);
    if (primaryHasFullRtRw) {
      mergedRt = primary.rt;
      mergedRw = primary.rw;
    } else if (fallbackHasFullRtRw) {
      mergedRt = fallback.rt;
      mergedRw = fallback.rw;
    } else {
      mergedRt = _isValidRtRwPart(primary.rt)
          ? primary.rt
          : (_isValidRtRwPart(fallback.rt) ? fallback.rt : null);
      mergedRw = _isValidRtRwPart(primary.rw)
          ? primary.rw
          : (_isValidRtRwPart(fallback.rw) ? fallback.rw : null);
    }

    return _finalizeModel(
      nik: mergedNik,
      name: pickNonEmpty(primary.name, fallback.name),
      birthDay: pickNonEmpty(primary.birthDay, fallback.birthDay),
      placeBirth: pickNonEmpty(primary.placeBirth, fallback.placeBirth),
      gender: pickNonEmpty(primary.gender, fallback.gender),
      address: pickNonEmpty(primary.address, fallback.address),
      rt: mergedRt,
      rw: mergedRw,
      subDistrict: pickNonEmpty(primary.subDistrict, fallback.subDistrict),
      district: pickNonEmpty(primary.district, fallback.district),
      province: pickNonEmpty(primary.province, fallback.province),
      city: mergedCity,
      religion: pickNonEmpty(primary.religion, fallback.religion),
      marital: pickNonEmpty(primary.marital, fallback.marital),
      occupation: pickNonEmpty(primary.occupation, fallback.occupation),
      nationality: pickNonEmpty(primary.nationality, fallback.nationality),
      validUntil: pickNonEmpty(primary.validUntil, fallback.validUntil),
      bloodType: pickNonEmpty(primary.bloodType, fallback.bloodType),
      rawText: pickNonEmpty(primary.rawText, fallback.rawText),
    );
  }

  static KtpModel _finalizeModel({
    required String? nik,
    required String? name,
    required String? birthDay,
    required String? placeBirth,
    required String? gender,
    required String? address,
    required String? rt,
    required String? rw,
    required String? subDistrict,
    required String? district,
    required String? province,
    required String? city,
    required String? religion,
    required String? marital,
    required String? occupation,
    required String? nationality,
    required String? validUntil,
    required String? bloodType,
    required String? rawText,
  }) {
    final List<String> notes = [];
    double score = 0.0;

    if (nik != null && nik.length >= 4) {
      final code2 = nik.substring(0, 2);
      final code4 = nik.substring(0, 4);
      final expectedProv = KtpRegionData.getProvinceByCode(code2);
      final expectedRegency = KtpRegionData.getRegencyByCode(code4);

      if (expectedProv != null) {
        if (province == null || province.isEmpty) {
          province = expectedProv;
          notes.add('Provinsi diisi otomatis dari NIK ($expectedProv)');
        } else {
          final normProv = province.toUpperCase().replaceAll('PROVINSI', '').trim();
          if (KtpRegionData.isProvinceMatching(nik, province)) {
            province = expectedProv;
            score += 0.15;
          } else if (normProv.similarityTo(expectedProv) >= 0.65) {
            province = expectedProv;
            score += 0.15;
          } else {
            notes.add(
                'Peringatan: Teks provinsi berbeda dengan kode wilayah NIK');
          }
        }
      }

      if (expectedRegency != null) {
        if (_isInvalidCityValue(city)) {
          city = expectedRegency;
          notes
              .add('Kota/Kabupaten diisi otomatis dari NIK ($expectedRegency)');
        } else {
          final upperCity = city!.toUpperCase().trim();
          final regencyCore =
              expectedRegency.replaceAll(RegExp(r'^(KABUPATEN|KOTA)\s+'), '');
          if (upperCity.contains(regencyCore)) {
            score += 0.15;
          } else if (upperCity.similarityTo(expectedRegency) >= 0.78) {
            city = expectedRegency;
            score += 0.15;
          }
        }
      }
    }

    if (province != null && province.isNotEmpty) {
      final normProv = province.toUpperCase().replaceAll('PROVINSI', '').trim();
      if (!KtpRegionData.provinces.values.contains(normProv)) {
        final matchedProv = normProv.correctWord(
          KtpRegionData.provinces.values.toList(),
        );
        if (matchedProv != null && normProv.similarityTo(matchedProv) >= 0.72) {
          province = matchedProv;
        }
      }
    }

    if (nik != null && nik.isPlausibleNik) {
      score += 0.30;
    } else if (nik != null && nik.length == 16) {
      score += 0.15;
    } else {
      notes.add('Peringatan: NIK tidak valid 16 digit');
    }

    if (nik != null && nik.isPlausibleNik) {
      final int nikDay = int.parse(nik.substring(6, 8));
      final String expectedGender = nikDay > 40 ? 'PEREMPUAN' : 'LAKI-LAKI';
      final int rawDay = nikDay > 40 ? nikDay - 40 : nikDay;
      final String expectedBirthPattern =
          '${rawDay.toString().padLeft(2, '0')}-${nik.substring(8, 10)}';

      if (gender == expectedGender) {
        score += 0.10;
      } else if (gender != null && gender.isNotEmpty) {
        notes.add(
            'Peringatan: Jenis kelamin ($gender) tidak sesuai dengan NIK ($expectedGender)');
      }
      if (birthDay != null && birthDay.startsWith(expectedBirthPattern)) {
        score += 0.10;
      } else if (birthDay != null && birthDay.isNotEmpty) {
        notes.add(
            'Peringatan: Tanggal lahir ($birthDay) tidak sesuai dengan NIK ($expectedBirthPattern)');
      }
    }

    if (name != null && name.length >= 3) score += 0.10;
    if (placeBirth != null && placeBirth.isNotEmpty) score += 0.05;
    if (address != null && address.isNotEmpty) score += 0.05;

    if (!_isValidRtRwPart(rt) || !_isValidRtRwPart(rw)) {
      notes.add('Peringatan: RT/RW tidak terbaca lengkap');
    }

    final double confidenceScore = score.clamp(0.0, 1.0);
    final bool isDukcapilReady = (nik != null && nik.isPlausibleNik) &&
        (name != null && name.isNotEmpty) &&
        (birthDay != null && birthDay.isNotEmpty) &&
        (gender != null && gender.isNotEmpty);

    if (kDebugMode) {
      print('========================================');
      print('=============== RESULT =================');
      print('NIK: $nik');
      print('Name: $name');
      print('Birth Day: $birthDay');
      print('Place of Birth: $placeBirth');
      print('Gender: $gender');
      print('Address: $address');
      print('RT/RW: $rt / $rw');
      print('Sub-District: $subDistrict');
      print('District: $district');
      print('Province: $province');
      print('City: $city');
      print('Religion: $religion');
      print('Marital Status: $marital');
      print('Occupation: $occupation');
      print('Nationality: $nationality');
      print('Valid Until: $validUntil');
      print('Confidence Score: ${(confidenceScore * 100).toStringAsFixed(1)}%');
      print('Dukcapil Ready: $isDukcapilReady');
      print('============= END RESULT ===============');
      print('========================================');
    }

    return KtpModel(
      address: address,
      district: district,
      gender: gender,
      marital: marital,
      name: name,
      birthDay: birthDay,
      placeBirth: placeBirth,
      nationality: nationality,
      nik: nik,
      occupation: occupation,
      religion: religion,
      rt: rt,
      rw: rw,
      subDistrict: subDistrict,
      province: province,
      city: city,
      validUntil: validUntil,
      bloodType: bloodType,
      rawText: rawText,
      confidenceScore: double.parse(confidenceScore.toStringAsFixed(2)),
      isDukcapilReady: isDukcapilReady,
      validationNotes: notes,
    );
  }

  static bool _isReadableTextField(String? value, {int minLen = 2}) {
    if (value == null) return false;
    final trimmed = value.trim().toUpperCase();
    if (trimmed.length < minLen) return false;
    final letters = trimmed.replaceAll(RegExp(r'[^A-Z]'), '');
    if (letters.length < minLen) return false;
    const pureLabels = {
      'NIK',
      'NAMA',
      'TEMPAT',
      'LAHIR',
      'JENIS KELAMIN',
      'ALAMAT',
      'KEL DESA',
      'KECAMATAN',
      'AGAMA',
      'STATUS PERKAWINAN',
      'PEKERJAAN',
      'KEWARGANEGARAAN',
      'BERLAKU HINGGA',
    };
    return !pureLabels.contains(trimmed);
  }

  static bool _rawTextExplicitlyHasEmptyRtRw(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return false;
    return RegExp(
      r'RT\s*/?\s*RW\s*[:\s\-]*(?:0{1,3}\s*/\s*0{1,3}|-\s*/\s*-)',
      caseSensitive: false,
    ).hasMatch(rawText);
  }

  static int _countKtpKeywords(String rawText) {
    if (rawText.trim().isEmpty) return 0;
    final upper = rawText.toUpperCase();
    const keywords = [
      'PROVINSI',
      'KABUPATEN',
      'KOTA',
      'NIK',
      'NAMA',
      'TEMPAT',
      'LAHIR',
      'JENIS',
      'KELAMIN',
      'ALAMAT',
      'RT/RW',
      'KEL/DESA',
      'KECAMATAN',
      'AGAMA',
      'PERKAWINAN',
      'PEKERJAAN',
      'KEWARGA',
      'BERLAKU',
    ];
    int count = 0;
    for (final kw in keywords) {
      if (upper.contains(kw)) count++;
    }
    return count;
  }

  static bool _isDetailedKtpComplete(
    KtpModel model, {
    KtpValidationOptions options = const KtpValidationOptions(),
  }) {
    if (!validateKtpReadability(model, options: options).isValid) return false;
    return model.confidenceScore >= 0.85 &&
        model.rt != null &&
        model.rw != null &&
        model.city != null &&
        model.district != null &&
        model.subDistrict != null &&
        model.address != null &&
        model.nationality != null &&
        model.religion != null &&
        model.occupation != null &&
        model.marital != null &&
        model.placeBirth != null &&
        model.validUntil != null;
  }

  /// Validates that [model] was extracted from a clear, genuine Indonesian e-KTP
  /// and satisfies optional [KtpValidationOptions] (NIK/name matching & strict
  /// field readability). Returns actionable Indonesian feedback for end users.
  static KtpReadabilityResult validateKtpReadability(
    KtpModel model, {
    KtpValidationOptions options = const KtpValidationOptions(),
  }) {
    final rawText = model.rawText ?? '';
    final keywordCount = _countKtpKeywords(rawText);
    final nik = model.nik?.trim();

    if (nik == null || nik.isEmpty) {
      return KtpReadabilityResult(
        isValid: false,
        errorMessage: keywordCount < 2
            ? 'Foto bukan e-KTP valid atau terlalu buram. Posisikan seluruh e-KTP di dalam bingkai.'
            : 'NIK (16 digit) pada e-KTP tidak terbaca. Pastikan foto fokus, terang, dan tidak silau.',
        unreadableFields: const ['NIK'],
        confidenceScore: model.confidenceScore,
      );
    }

    if (nik.length != 16 || !nik.isPlausibleNik) {
      return KtpReadabilityResult(
        isValid: false,
        errorMessage:
            'Nomor NIK e-KTP kurang jelas terbaca ($nik). Ulangi foto dengan lebih fokus.',
        unreadableFields: const ['NIK'],
        confidenceScore: model.confidenceScore,
      );
    }

    final expectedNik = normalizeDigits16(options.expectedNik);
    if (expectedNik != null && nik != expectedNik) {
      return KtpReadabilityResult(
        isValid: false,
        errorMessage:
            'NIK pada e-KTP ($nik) tidak sesuai dengan NIK saat registrasi.',
        confidenceScore: model.confidenceScore,
      );
    }

    final bool hasName = _isReadableTextField(model.name, minLen: 2);
    final bool hasBirth = _isReadableTextField(model.placeBirth, minLen: 2) &&
        model.birthDay != null &&
        RegExp(r'^\d{2}-\d{2}-\d{4}$').hasMatch(model.birthDay!);
    final bool hasGender =
        model.gender == 'LAKI-LAKI' || model.gender == 'PEREMPUAN';
    final bool hasAddress = _isReadableTextField(model.address, minLen: 3);
    final bool hasRtRw =
        (_isValidRtRwPart(model.rt) && _isValidRtRwPart(model.rw)) ||
            _rawTextExplicitlyHasEmptyRtRw(rawText);
    final bool hasSubDistrict =
        _isReadableTextField(model.subDistrict, minLen: 3);
    final bool hasDistrict = _isReadableTextField(model.district, minLen: 3);
    final bool hasProvinceAndCity =
        _isReadableTextField(model.province, minLen: 3) &&
            !_isInvalidCityValue(model.city);

    final List<String> unreadable = [];
    if (!hasName) unreadable.add('Nama');
    if (!hasBirth) unreadable.add('Tempat/Tgl Lahir');
    if (!hasGender) unreadable.add('Jenis Kelamin');
    if (!hasAddress) unreadable.add('Alamat');
    if (!hasRtRw) unreadable.add('RT/RW');
    if (!hasSubDistrict) unreadable.add('Kel/Desa');
    if (!hasDistrict) unreadable.add('Kecamatan');
    if (!hasProvinceAndCity) unreadable.add('Provinsi/Kabupaten');

    final expectedName = options.expectedName?.trim();
    if (expectedName != null && expectedName.isNotEmpty) {
      if (!hasName) {
        return KtpReadabilityResult(
          isValid: false,
          errorMessage:
              'Foto KTP kurang jelas: bagian Nama tidak terbaca. Ulangi foto dengan cahaya terang & fokus.',
          unreadableFields: unreadable,
          confidenceScore: model.confidenceScore,
        );
      }
      final hasMatchedName = matchesNameInDocument(
        expectedName,
        rawText,
        additionalCandidates: [model.name],
        allowAbbreviationAndTitles: expectedNik != null && nik == expectedNik,
      );
      if (!hasMatchedName) {
        return KtpReadabilityResult(
          isValid: false,
          errorMessage:
              'Nama pada e-KTP tidak sesuai dengan nama pendaftaran Anda.',
          unreadableFields: unreadable,
          confidenceScore: model.confidenceScore,
        );
      }
    }

    if (!options.strictReadability) {
      return KtpReadabilityResult(
        isValid: true,
        confidenceScore: model.confidenceScore,
      );
    }

    if (unreadable.isNotEmpty) {
      final msg = unreadable.length <= 3
          ? 'Foto KTP kurang jelas: bagian ${unreadable.join(', ')} tidak terbaca. Ulangi di tempat terang & fokus.'
          : 'Foto KTP Anda kurang jelas sehingga teks tidak terbaca utuh. Ulangi dengan cahaya terang & fokus.';
      return KtpReadabilityResult(
        isValid: false,
        errorMessage: msg,
        unreadableFields: unreadable,
        confidenceScore: model.confidenceScore,
      );
    }

    int secondaryReadable = 0;
    for (final v in [
      model.religion,
      model.marital,
      model.occupation,
      model.nationality,
      model.validUntil,
    ]) {
      if (v != null && v.trim().isNotEmpty) secondaryReadable++;
    }

    if (secondaryReadable < 3 ||
        !model.isDukcapilReady ||
        model.confidenceScore < options.minConfidenceScore) {
      return KtpReadabilityResult(
        isValid: false,
        errorMessage:
            'Foto KTP Anda kurang jelas atau terkena pantulan cahaya. Ulangi foto agar semua data terbaca jelas.',
        confidenceScore: model.confidenceScore,
      );
    }

    return KtpReadabilityResult(
      isValid: true,
      confidenceScore: model.confidenceScore,
    );
  }

  /// Runs multi-pass KTP OCR extraction, automatically triggering zoomed card
  /// region crops (`text_col`, `upper`, `lower`, `gray_enh`) whenever initial
  /// passes leave missing fields or fail [validateKtpReadability].
  static Future<KtpModel> extractKtpWithZoomFallback({
    required File primaryImage,
    File? secondaryImage,
    required File originalImage,
    KtpValidationOptions options = const KtpValidationOptions(),
  }) async {
    final List<KtpModel> candidates = [];
    final Set<String> seenPaths = {};
    final List<File> tempFiles = [];

    Future<KtpModel> addPass(File file) async {
      if (!seenPaths.add(file.path)) return candidates.last;
      final model = await extractKtp(file);
      candidates.add(model);
      return model;
    }

    try {
      await addPass(primaryImage);
      var merged = pickBestAndMerge(candidates);
      if (_isDetailedKtpComplete(merged, options: options)) {
        return merged;
      }

      if (seenPaths.contains(originalImage.path) == false) {
        await addPass(originalImage);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          return merged;
        }
      }

      if (secondaryImage != null && !seenPaths.contains(secondaryImage.path)) {
        await addPass(secondaryImage);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          return merged;
        }
      }

      // Zoomed multi-band KTP OCR pass (similar to zoomed KK table passes)
      File zoomSource = primaryImage;
      List<File> zoomedBands = await DocumentCropper.createZoomedKtpBands(
        zoomSource,
      );
      if (zoomedBands.isEmpty &&
          secondaryImage != null &&
          secondaryImage.path != zoomSource.path) {
        zoomedBands = await DocumentCropper.createZoomedKtpBands(
          secondaryImage,
        );
      }
      if (zoomedBands.isEmpty) {
        final File? rectifiedCard = await DocumentCropper.cropDocument(
          originalImage,
          SmartDocumentType.ktp,
        );
        if (rectifiedCard != null) {
          tempFiles.add(rectifiedCard);
          zoomedBands = await DocumentCropper.createZoomedKtpBands(
            rectifiedCard,
          );
        }
      }
      if (zoomedBands.isEmpty) {
        final File? enhancedCopy =
            await DocumentCropper.createEnhancedOcrCopy(primaryImage);
        if (enhancedCopy != null) {
          zoomedBands = [enhancedCopy];
        }
      }

      tempFiles.addAll(zoomedBands);

      for (final bandFile in zoomedBands) {
        await addPass(bandFile);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          return merged;
        }
      }

      return merged;
    } finally {
      for (final f in tempFiles) {
        try {
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    }
  }

  /// Crops the passport area from the provided image using object detection.
  ///
  /// This method uses ML Kit object detection to detect and crop the passport
  /// area, specifically focusing on the MRZ (Machine Readable Zone) at the bottom.
  ///
  /// [imageFile]: The image file containing the passport.
  static Future<File?> cropImageForPassport(File imageFile) async {
    final modelPath = await getAssetPath(
        'packages/smart_id_extractor/assets/custom_models/object_labeler.tflite');
    final options = LocalObjectDetectorOptions(
      modelPath: modelPath,
      mode: DetectionMode.single,
      classifyObjects: true,
      multipleObjects: true,
    );

    final ObjectDetector detector = ObjectDetector(options: options);
    final InputImage inputImage = InputImage.fromFile(imageFile);
    final result = await detector.processImage(inputImage);

    File? mrzCropped;

    for (final object in result) {
      if (kDebugMode) {
        print('Object found for passport: ${object.boundingBox}');
      }

      if (object.labels.firstOrNull?.text == "Driver's license") {
        final aspectRatio =
            (object.boundingBox.right - object.boundingBox.left) /
                (object.boundingBox.bottom - object.boundingBox.top);

        if (aspectRatio > 1.2 && aspectRatio < 2.0) {
          mrzCropped =
              await cropPassportMrz(File(inputImage.filePath!), object);
          break;
        }
      }
    }

    await detector.close();
    return mrzCropped;
  }

  /// Extracts passport MRZ information from the provided image file.
  ///
  /// This method performs text recognition on the MRZ area to extract
  /// passport fields according to ICAO standards.
  ///
  /// [imageFile]: The image file of the passport MRZ.
  static Future<PassportModel> extractPassport(File imageFile) async {
    final TextRecognizer recognizer = TextRecognizer();
    final InputImage inputImage = InputImage.fromFile(imageFile);
    final RecognizedText recognizedText =
        await recognizer.processImage(inputImage);
    await recognizer.close();

    return extractMrzFromOcr(recognizedText);
  }

  /// Extracts passport MRZ information from recognized text.
  ///
  /// This method parses the recognized text from OCR according to ICAO
  /// MRZ standards and returns a [PassportModel] containing the extracted data.
  ///
  /// [recognizedText]: The recognized text from OCR.
  static PassportModel extractMrzFromOcr(RecognizedText recognizedText) {
    if (kDebugMode) {
      print('MRZ Result text: ${recognizedText.text}');
    }

    final List<String> mrzLines =
        recognizedText.text.extractMrzLines(recognizedText.text);

    if (mrzLines.length < 2) {
      if (kDebugMode) {
        print('Insufficient MRZ lines found: ${mrzLines.length}');
      }
      return const PassportModel();
    }

    final String line1 = mrzLines[0];
    final String line2 = mrzLines[1];

    if (kDebugMode) {
      print('MRZ Line 1: $line1');
      print('MRZ Line 2: $line2');
    }

    String? documentType;
    String? issuingCountry;
    String? surname;
    String? givenNames;
    String? passportNumber;
    String? nationality;
    String? birthDate;
    String? gender;
    String? expiryDate;
    String? personalNumber;
    String? compositeCheckDigit;

    if (line1.startsWith('P<')) {
      documentType = 'P';
      issuingCountry = line1.substring(2, 5).replaceAll('<', '');

      final nameSection = line1.substring(5);
      final nameParts = nameSection.split('<<');

      if (nameParts.isNotEmpty) {
        surname = nameParts[0].replaceAll('<', ' ').trim();
      }

      if (nameParts.length > 1) {
        givenNames = nameParts[1].replaceAll('<', ' ').trim();
      }
    }

    if (line2.length >= 44) {
      final passportSection = line2.substring(0, 9);
      passportNumber = passportSection.replaceAll('<', '').trim();
      if (passportNumber.isEmpty) passportNumber = null;

      final passportCheckDigit = line2.substring(9, 10);
      if (passportNumber != null) {
        final isValidPassport =
            validateMrzChecksum(passportNumber, passportCheckDigit);
        if (kDebugMode) {
          print('Passport number validation: $isValidPassport');
        }
      }

      nationality = line2.substring(10, 13).replaceAll('<', '');
      if (nationality.isEmpty) nationality = null;

      final birthDateRaw = line2.substring(13, 19);
      if (birthDateRaw.replaceAll('<', '').length == 6) {
        birthDate = birthDateRaw;
        final birthCheckDigit = line2.substring(19, 20);
        final isValidBirth = validateMrzChecksum(birthDateRaw, birthCheckDigit);
        if (kDebugMode) {
          print('Birth date validation: $isValidBirth');
        }
      }

      gender = line2.substring(20, 21);
      if (gender == '<') gender = null;

      final expiryDateRaw = line2.substring(21, 27);
      if (expiryDateRaw.replaceAll('<', '').length == 6) {
        expiryDate = expiryDateRaw;
        final expiryCheckDigit = line2.substring(27, 28);
        final isValidExpiry =
            validateMrzChecksum(expiryDateRaw, expiryCheckDigit);
        if (kDebugMode) {
          print('Expiry date validation: $isValidExpiry');
        }
      }

      if (line2.length > 28) {
        personalNumber = line2.substring(28, 42).replaceAll('<', '');
        if (personalNumber.isEmpty) personalNumber = null;

        compositeCheckDigit = line2.substring(43, 44);
      }
    }

    if (kDebugMode) {
      print('========================================');
      print('============ MRZ RESULT ================');
      print('Document Type: $documentType');
      print('Issuing Country: $issuingCountry');
      print('Surname: $surname');
      print('Given Names: $givenNames');
      print('Passport Number: $passportNumber');
      print('Nationality: $nationality');
      print('Birth Date: $birthDate');
      print('Gender: $gender');
      print('Expiry Date: $expiryDate');
      print('Personal Number: $personalNumber');
      print('Composite Check Digit: $compositeCheckDigit');
      print('=========== END MRZ RESULT =============');
      print('========================================');
    }

    return PassportModel(
      documentType: documentType,
      issuingCountry: issuingCountry,
      surname: surname,
      givenNames: givenNames,
      passportNumber: passportNumber,
      nationality: nationality,
      birthDate: birthDate,
      gender: gender,
      expiryDate: expiryDate,
      personalNumber: personalNumber,
      compositeCheckDigit: compositeCheckDigit,
      mrz1: line1,
      mrz2: line2,
    );
  }

  /// Validates whether the provided image file is an authentic Indonesian Kartu Keluarga (KK).
  ///
  /// Evaluates document structure against [options] (e.g. 16-digit Nomor KK requirement,
  /// header detection, and characteristic keyword density).
  ///
  /// [imageFile]: The image file containing the Kartu Keluarga document.
  /// [options]: Validation criteria to apply (e.g. requireNomorKk, requireHeader, minKeywordMatches).
  static Future<KartuKeluargaValidationResult> validateKartuKeluarga(
    File imageFile, {
    KartuKeluargaValidationOptions options =
        const KartuKeluargaValidationOptions(),
  }) async {
    final TextRecognizer recognizer = TextRecognizer();
    try {
      final InputImage inputImage = InputImage.fromFile(imageFile);
      final RecognizedText recognizedText =
          await recognizer.processImage(inputImage);

      return KkExtractorHelper.validateFromText(
        recognizedText.text,
        options: options,
        recognizedText: recognizedText,
      );
    } finally {
      await recognizer.close();
    }
  }

  /// Validates whether raw OCR text represents an authentic Kartu Keluarga.
  ///
  /// Useful for offline or test evaluations without reprocessing images.
  ///
  /// [rawText]: Raw text output from OCR.
  /// [options]: Validation criteria to apply.
  static KartuKeluargaValidationResult validateKartuKeluargaFromText(
    String rawText, {
    KartuKeluargaValidationOptions options =
        const KartuKeluargaValidationOptions(),
  }) {
    return KkExtractorHelper.validateFromText(rawText, options: options);
  }

  /// Convenience boolean check to quickly verify if an image is a Kartu Keluarga.
  ///
  /// Returns `true` if all default mandatory criteria (16-digit No KK, header, keywords) pass.
  static Future<bool> isKartuKeluarga(
    File imageFile, {
    bool requireNomorKk = true,
    int minKeywordMatches = 3,
  }) async {
    final result = await validateKartuKeluarga(
      imageFile,
      options: KartuKeluargaValidationOptions(
        requireNomorKk: requireNomorKk,
        minKeywordMatches: minKeywordMatches,
      ),
    );
    return result.isValid;
  }

  /// Extracts structured data from a Kartu Keluarga image.
  static Future<KartuKeluargaModel> extractKartuKeluarga(File imageFile) async {
    final validation = await validateKartuKeluarga(
      imageFile,
      options: const KartuKeluargaValidationOptions(
        requireNomorKk: false,
        requireHeader: false,
        minKeywordMatches: 1,
      ),
    );
    return validation.data ?? const KartuKeluargaModel();
  }

  /// Extracts structured data from raw Kartu Keluarga OCR text.
  static KartuKeluargaModel extractKartuKeluargaFromText(String rawText) {
    final validation = validateKartuKeluargaFromText(
      rawText,
      options: const KartuKeluargaValidationOptions(
        requireNomorKk: false,
        requireHeader: false,
        minKeywordMatches: 1,
      ),
    );
    return validation.data ?? const KartuKeluargaModel();
  }

  // ---------------------------------------------------------------------------
  // Surat Keterangan Sehat / Dokter Verification & Extraction
  // ---------------------------------------------------------------------------

  /// Validates an image against authentic Indonesian Surat Keterangan Sehat/Dokter criteria.
  static Future<SuratSehatValidationResult> validateSuratSehat(
    File imageFile, {
    SuratSehatValidationOptions options = const SuratSehatValidationOptions(),
  }) async {
    final TextRecognizer recognizer = TextRecognizer();
    try {
      final InputImage inputImage = InputImage.fromFile(imageFile);
      final RecognizedText recognizedText =
          await recognizer.processImage(inputImage);

      return SuratSehatExtractorHelper.validateFromText(
        recognizedText.text,
        options: options,
        recognizedText: recognizedText,
      );
    } finally {
      await recognizer.close();
    }
  }

  /// Validates whether raw OCR text represents an authentic Surat Keterangan Sehat.
  static SuratSehatValidationResult validateSuratSehatFromText(
    String rawText, {
    SuratSehatValidationOptions options = const SuratSehatValidationOptions(),
  }) {
    return SuratSehatExtractorHelper.validateFromText(rawText,
        options: options);
  }

  /// Convenience boolean check to quickly verify if an image is a Surat Keterangan Sehat.
  static Future<bool> isSuratSehat(
    File imageFile, {
    bool requireHeader = true,
    int minKeywordMatches = 2,
  }) async {
    final result = await validateSuratSehat(
      imageFile,
      options: SuratSehatValidationOptions(
        requireHeader: requireHeader,
        minKeywordMatches: minKeywordMatches,
      ),
    );
    return result.isValid;
  }

  /// Extracts structured data from a Surat Keterangan Sehat image.
  static Future<SuratSehatModel> extractSuratSehat(File imageFile) async {
    final validation = await validateSuratSehat(
      imageFile,
      options: const SuratSehatValidationOptions(
        requireHeader: false,
        minKeywordMatches: 1,
      ),
    );
    return validation.data ?? const SuratSehatModel();
  }

  /// Extracts structured data from raw Surat Keterangan Sehat OCR text.
  static SuratSehatModel extractSuratSehatFromText(String rawText) {
    return SuratSehatExtractorHelper.parseFromText(rawText);
  }

  // ===========================================================================
  // SIM (SURAT IZIN MENGEMUDI) VALIDATION METHODS
  // ===========================================================================

  /// Validates whether an image file is an authentic Indonesian SIM (Surat Izin Mengemudi).
  static Future<SimValidationResult> validateSim(
    File imageFile, {
    SimValidationOptions options = const SimValidationOptions(),
  }) async {
    final inputImage = InputImage.fromFile(imageFile);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final recognizedText = await recognizer.processImage(inputImage);
      return SimExtractorHelper.validateFromText(
        recognizedText.text,
        options: options,
        recognizedText: recognizedText,
      );
    } finally {
      await recognizer.close();
    }
  }

  /// Validates whether a raw OCR text belongs to an authentic Indonesian SIM.
  static SimValidationResult validateSimFromText(
    String rawText, {
    SimValidationOptions options = const SimValidationOptions(),
  }) {
    return SimExtractorHelper.validateFromText(rawText, options: options);
  }

  /// Convenience boolean check to quickly verify if an image is a SIM card.
  static Future<bool> isSim(
    File imageFile, {
    bool requireHeader = true,
    bool requireGolongan = false,
    int minKeywordMatches = 2,
  }) async {
    final result = await validateSim(
      imageFile,
      options: SimValidationOptions(
        requireHeader: requireHeader,
        requireGolongan: requireGolongan,
        minKeywordMatches: minKeywordMatches,
      ),
    );
    return result.isValid;
  }
}

/// Primary alias for [KtpExtractor] representing smart multi-document extraction.
typedef SmartIdExtractor = KtpExtractor;

/// Backward-compatible alias for existing implementations.
typedef SmartExtractorPro = KtpExtractor;

/// Alias for [KtpExtractor] representing the unified KTP & Kartu Keluarga extractor.
typedef KtpKkExtractor = KtpExtractor;
