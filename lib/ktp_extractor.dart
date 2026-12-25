import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:string_similarity/string_similarity.dart';
import 'utils/ext.dart';
import 'utils/ktp_region_data.dart';
import 'utils/ocr.dart';
import 'utils/utils.dart';

import 'models/kartu_keluarga_model.dart';
import 'models/kartu_keluarga_validation.dart';
import 'models/ktp_crop_result.dart';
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
import 'utils/ktp_visual_detector.dart';
import 'utils/sim_extractor_helper.dart';
import 'utils/surat_sehat_extractor_helper.dart';

export 'models/kartu_keluarga_model.dart';
export 'models/kartu_keluarga_validation.dart';
export 'models/ktp_camera_result.dart';
export 'models/ktp_crop_result.dart';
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
export 'utils/ktp_live_tracker.dart'
    show KtpTrackingStatus, KtpTrackingSnapshot;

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
  /// Uses 360° text-guided orientation normalization, ID-1 card boundary estimation,
  /// and validated 4-corner perspective correction, with TFLite object detection fallback.
  ///
  /// Returns `null` when [imageFile] is already cleanly cropped or no confident card
  /// boundary is detected, keeping the original image intact for OCR.
  ///
  /// [imageFile]: The image file containing the KTP.
  /// OCR-free Stage 1 (`DETECT -> CROP`): detects the physical KTP quad purely
  /// from visual boundaries (and TFLite card detector fallback), normalizes EXIF
  /// and `0°/90°/180°/270°` geometry into ID-1 landscape (`1.5858:1`) with safe
  /// padding, and returns an inspectable [KtpCropResult] *before* running OCR.
  static Future<KtpCropResult> detectAndCropKtp(
    File imageFile, {
    bool saveNormalizedDebugFile = false,
  }) async {
    final KtpCropResult visual = await KtpVisualDetector.detectAndCrop(
      imageFile,
      saveNormalizedDebugFile: saveNormalizedDebugFile,
    );
    if (visual.detected || visual.isAlreadyTightlyCropped) {
      return visual;
    }

    // 2. Fallback to OCR-free TFLite Object Detection (accept only plausible ID-1 bounds)
    final Stopwatch tfliteSw = Stopwatch()..start();
    try {
      final modelPath = await getAssetPath(
          'packages/smart_id_extractor/assets/custom_models/object_labeler.tflite');

      final options = LocalObjectDetectorOptions(
        mode: DetectionMode.single,
        modelPath: modelPath,
        classifyObjects: true,
        multipleObjects: true,
      );

      final ObjectDetector detector = ObjectDetector(options: options);
      try {
        final InputImage inputImage = InputImage.fromFile(imageFile);
        final result = await detector.processImage(inputImage);

        for (final object in result) {
          if (kDebugMode) {
            print('Object found: ${object.labels.map((e) => e.text)}');
          }
          if (object.labels.firstOrNull?.text == "Driver's license") {
            final box = object.boundingBox;
            final double bw = box.width;
            final double bh = box.height;
            final double ratio = bh > 0 ? bw / bh : 0.0;
            final bool isLandscapeCard =
                bw >= 240 && bh >= 150 && ratio >= 1.20 && ratio <= 2.05;
            final bool isPortraitCard = bh >= 240 &&
                bw >= 150 &&
                ratio >= (1.0 / 2.05) &&
                ratio <= (1.0 / 1.20);
            if (isLandscapeCard || isPortraitCard) {
              File? imageCropped =
                  await cropImage(File(inputImage.filePath!), object);
              int orientDeg = 0;
              if (imageCropped != null && isPortraitCard) {
                final rotated =
                    await DocumentCropper.createRotatedCopy(imageCropped, 90);
                if (rotated != null) {
                  try {
                    if (await imageCropped.exists()) {
                      await imageCropped.delete();
                    }
                  } catch (_) {}
                  imageCropped = rotated;
                  orientDeg = 90;
                }
              }
              if (imageCropped != null) {
                tfliteSw.stop();
                int? cw;
                int? ch;
                if (saveNormalizedDebugFile) {
                  final decoded =
                      await img.decodeImageFile(imageCropped.absolute.path);
                  cw = decoded?.width;
                  ch = decoded?.height;
                }
                return KtpCropResult(
                  detected: true,
                  croppedFile: imageCropped,
                  inputFile: imageFile,
                  orientationDegrees: orientDeg,
                  confidence: 0.72,
                  method: 'tflite_object_labeler',
                  statusMessage:
                      'KTP ditemukan melalui fallback detektor objek.',
                  normalizedFile: visual.normalizedFile,
                  sourceWidth: visual.sourceWidth,
                  sourceHeight: visual.sourceHeight,
                  croppedWidth: cw,
                  croppedHeight: ch,
                  cropDurationMs:
                      visual.cropDurationMs + tfliteSw.elapsedMilliseconds,
                );
              }
            }
            break;
          }
        }
      } finally {
        await detector.close();
      }
    } catch (e) {
      if (kDebugMode) {
        print('TFLite card fallback error, keeping original image: $e');
      }
    }

    return visual;
  }

  /// Crops and perspective-corrects the KTP card inside [imageFile] using
  /// OCR-free `DETECT -> CROP`. Returns `null` when [imageFile] is already a
  /// tight ID-1 crop or when no confident card bounds are detected (keeping
  /// [imageFile] as fallback).
  static Future<File?> cropImageForKtp(File imageFile) async {
    final KtpCropResult cropResult = await detectAndCropKtp(imageFile);
    return cropResult.croppedFile;
  }

  /// Estimates full `[-180, 180]` card tilt/rotation angle using circular mean
  /// + inlier median so upright (`0°`), tilted (`±15°`), sideways (`±90°`), and
  /// upside-down (`180°`) KTP captures are all normalized cleanly.
  static double _estimateKtpTiltDegrees(RecognizedText recognizedText) {
    final List<double> anglesRad = [];
    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        if (line.cornerPoints.length < 2) continue;
        final p0 = line.cornerPoints[0];
        final p1 = line.cornerPoints[1];
        final dx = (p1.x - p0.x).toDouble();
        final dy = (p1.y - p0.y).toDouble();
        if (sqrt(dx * dx + dy * dy) < 20.0) continue;
        anglesRad.add(atan2(dy, dx));
      }
    }
    if (anglesRad.isEmpty) return 0.0;

    double sumCos = 0.0;
    double sumSin = 0.0;
    for (final a in anglesRad) {
      sumCos += cos(a);
      sumSin += sin(a);
    }
    final double domRad = atan2(sumSin, sumCos);
    final List<double> inliersDeg = [];
    for (final a in anglesRad) {
      double diffDeg = (a - domRad) * 180.0 / pi;
      while (diffDeg > 180.0) {
        diffDeg -= 360.0;
      }
      while (diffDeg < -180.0) {
        diffDeg += 360.0;
      }
      if (diffDeg.abs() <= 35.0) {
        inliersDeg.add((domRad * 180.0 / pi) + diffDeg);
      }
    }
    if (inliersDeg.isEmpty) {
      return domRad * 180.0 / pi;
    }
    inliersDeg.sort();
    double med = inliersDeg[inliersDeg.length ~/ 2];
    while (med > 180.0) {
      med -= 360.0;
    }
    while (med <= -180.0) {
      med += 360.0;
    }
    return med;
  }

  /// Crops and rectifies the KTP card inside [imageFile] using pre-computed
  /// [recognizedText]. Shared by both direct crop calls and unit tests.
  static Future<File?> cropImageForKtpWithRecognizedText(
    File imageFile,
    RecognizedText recognizedText,
  ) async {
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
      'KATOLIK',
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

    if (!hasNik && (matchedKeywords < 2 || fullText.length < 20)) {
      return null;
    }

    final double tiltAngle = _estimateKtpTiltDegrees(recognizedText);
    final double rad = tiltAngle * pi / 180.0;
    final double cosT = cos(rad);
    final double sinT = sin(rad);

    // Locate the primary KTP front card anchor (prefer full 16-digit NIK line)
    TextLine? nikLine;
    double? nikV;
    double? nikU;
    double nikHeight = 0.0;
    double nikWidth = 0.0;

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final lineDigits = line.text.filterNumbersOnly();
        final upperLine = line.text.toUpperCase();
        final bool isFullNik = lineDigits.length == 16;
        if (isFullNik || (nikLine == null && upperLine.contains('NIK'))) {
          nikLine = line;
          final r = line.boundingBox;
          nikU = (r.left + r.width / 2) * cosT + (r.top + r.height / 2) * sinT;
          nikV = -(r.left + r.width / 2) * sinT + (r.top + r.height / 2) * cosT;
          final double rotW = (r.width * cosT).abs() + (r.height * sinT).abs();
          final double rotH = (r.width * sinT).abs() + (r.height * cosT).abs();
          nikHeight = max(rotH, 20.0);
          nikWidth = max(rotW, nikHeight * 4.0);
          if (isFullNik) break;
        }
      }
      if (nikLine != null && nikLine.text.filterNumbersOnly().length == 16) {
        break;
      }
    }

    final double maxAboveNik = nikHeight > 0 ? nikHeight * 7.5 : 800.0;
    final double maxBelowNik = nikHeight > 0 ? nikHeight * 16.0 : 1600.0;
    final double maxHorizNik =
        nikHeight > 0 ? max(nikHeight * 30.0, nikWidth * 2.5) : 2500.0;

    double minU = double.infinity;
    double maxU = double.negativeInfinity;
    double minV = double.infinity;
    double maxV = double.negativeInfinity;
    final List<Offset> requiredXyPoints = [];

    void updateUV(double x, double y) {
      requiredXyPoints.add(Offset(x, y));
      final double u = x * cosT + y * sinT;
      final double v = -x * sinT + y * cosT;
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }

    void recordLinePoints(TextLine line) {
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

    const List<String> frontCardExclusiveKeywords = [
      'NIK',
      'NAMA',
      'TEMPAT',
      'LAHIR',
      'JENIS',
      'KELAMIN',
      'LAKI',
      'PEREMPUAN',
      'ALAMAT',
      'RT/RW',
      'KEL/DESA',
      'DESA',
      'KELURAHAN',
      'KECAMATAN',
      'PROVINSI',
      'KABUPATEN',
      'KOTA',
      'AGAMA',
      'STATUS',
      'PERKAWINAN',
      'ISLAM',
      'KRISTEN',
      'KATOLIK',
      'KATHOLIK',
      'HINDU',
      'BUDDHA',
      'PEKERJAAN',
      'KEWARGANEGARAAN',
      'WNI',
      'BERLAKU',
      'SEUMUR',
      'HIDUP',
      'DARAH',
    ];

    bool sawHeader = false;
    bool sawFooter = false;

    for (final block in recognizedText.blocks) {
      final blockText = block.text.toUpperCase();
      if (blockText.contains('KARTU TANDA PENDUDUK') &&
          !blockText.contains('NIK')) {
        continue;
      }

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
        if (blockText.contains('PROVINSI') ||
            blockText.contains('KABUPATEN') ||
            blockText.contains('KOTA')) {
          sawHeader = true;
        }
        if (blockText.contains('BERLAKU') ||
            blockText.contains('SEUMUR') ||
            blockText.contains('HIDUP') ||
            blockText.contains('PEKERJAAN') ||
            blockText.contains('KEWARGA')) {
          sawFooter = true;
        }
        for (final line in block.lines) {
          recordLinePoints(line);
        }
      }
    }

    if (minU >= maxU || minV >= maxV) {
      return null;
    }

    // Include adjacent right-side card fields (photo/signature/date) within front-card bounds
    final double marginV = nikHeight > 0 ? nikHeight * 2.2 : 45.0;
    final double marginURight =
        nikHeight > 0 ? max(nikHeight * 14.0, (maxU - minU) * 0.45) : 320.0;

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
          recordLinePoints(line);
        }
      }
    }

    final double textWidth = maxU - minU;
    final double textHeight = maxV - minV;
    if (textHeight < 35 || textWidth < 40) return null;

    var decoded = await img.decodeImageFile(imageFile.absolute.path);
    if (decoded == null) return null;
    decoded = img.bakeOrientation(decoded);

    final double imgW = decoded.width.toDouble();
    final double imgH = decoded.height.toDouble();

    // Estimate ID-1 card dimensions cleanly even when top or bottom lines were missed
    double cardHeight;
    double cardWidth;
    double cardVTop;

    if (sawHeader && sawFooter) {
      cardHeight = max(textHeight * 1.22, (textWidth * 1.12) / 1.5858);
      cardWidth = max(cardHeight * 1.5858, textWidth * 1.14);
      cardHeight = cardWidth / 1.5858;
      cardVTop = minV - (cardHeight * 0.065);
    } else if (sawHeader) {
      cardWidth = max(textWidth * 1.26, textHeight * 1.5858);
      cardHeight = cardWidth / 1.5858;
      cardVTop = minV - (cardHeight * 0.065);
    } else if (nikV != null && sawFooter) {
      final double estBotV = maxV + max(textHeight * 0.08, 12.0);
      cardHeight = max((estBotV - nikV) / 0.72, (textWidth * 1.14) / 1.5858);
      cardWidth = max(cardHeight * 1.5858, textWidth * 1.16);
      cardHeight = cardWidth / 1.5858;
      cardVTop = min(nikV - (cardHeight * 0.28), minV - (cardHeight * 0.065));
    } else if (nikV != null) {
      cardWidth = max(textWidth * 1.38, textHeight * 1.65);
      cardHeight = cardWidth / 1.5858;
      cardVTop = nikV - (cardHeight * 0.28);
    } else {
      cardHeight = max(textHeight * 1.24, (textWidth * 1.15) / 1.5858);
      cardWidth = cardHeight * 1.5858;
      cardVTop = minV - (cardHeight * 0.08);
    }

    double cardULeft = minU - (cardWidth * 0.06);
    if (maxU > cardULeft + (cardWidth * 0.93)) {
      final double expandedW = (maxU - cardULeft) / 0.93;
      if (expandedW <= cardWidth * 1.30) {
        cardWidth = expandedW;
        cardHeight = cardWidth / 1.5858;
      } else {
        cardWidth = max(cardWidth, (maxU - minU) * 1.12);
        cardHeight = cardWidth / 1.5858;
        cardULeft = minU - (cardWidth * 0.06);
      }
    }

    // Ensure every detected text edge stays safely inside [cardVTop, cardVTop + cardHeight]
    if (minV < cardVTop + cardHeight * 0.03) {
      cardVTop = minV - cardHeight * 0.05;
    }
    if (maxV > cardVTop + cardHeight * 0.96) {
      final double neededH = (maxV - cardVTop) / 0.95;
      if (neededH > cardHeight) {
        cardHeight = neededH;
        cardWidth = cardHeight * 1.5858;
      }
    }

    // Skip destructive re-crop if image is already cleanly upright & tightly framed
    final double srcRatio = imgW / imgH;
    if (tiltAngle.abs() <= 2.5 &&
        srcRatio >= 1.32 &&
        srcRatio <= 1.90 &&
        cardWidth >= imgW * 0.86 &&
        cardHeight >= imgH * 0.84) {
      return null;
    }

    final estRectUv = Rect.fromLTWH(cardULeft, cardVTop, cardWidth, cardHeight);

    // Refine into true 4-corner perspective quad using gradient + contrast boundaries
    CardCorners? selectedQuad = DocumentCropper.refineIdCardPerspectiveQuad(
      image: decoded,
      recognizedText: recognizedText,
      estRectUv: estRectUv,
      cosT: cosT,
      sinT: sinT,
      type: SmartDocumentType.ktp,
      requiredPoints: requiredXyPoints,
    );

    if (selectedQuad == null) {
      Offset toXY(double u, double v) =>
          Offset(u * cosT - v * sinT, u * sinT + v * cosT);
      final double padU = cardWidth * 0.03;
      final double padV = cardHeight * 0.03;
      final double fL = estRectUv.left - padU;
      final double fR = estRectUv.right + padU;
      final double fT = estRectUv.top - padV;
      final double fB = estRectUv.bottom + padV;
      final tl = toXY(fL, fT);
      final tr = toXY(fR, fT);
      final br = toXY(fR, fB);
      final bl = toXY(fL, fB);

      int insideCorners = 0;
      for (final c in [tl, tr, br, bl]) {
        if (c.dx >= -imgW * 0.08 &&
            c.dx <= imgW * 1.08 &&
            c.dy >= -imgH * 0.08 &&
            c.dy <= imgH * 1.08) {
          insideCorners++;
        }
      }
      if (insideCorners < 3) {
        return null;
      }

      selectedQuad = CardCorners(
        topLeft: tl,
        topRight: tr,
        bottomRight: br,
        bottomLeft: bl,
      );
    }

    final double quadW =
        ((selectedQuad.topRight - selectedQuad.topLeft).distance +
                (selectedQuad.bottomRight - selectedQuad.bottomLeft).distance) /
            2.0;
    final double quadH =
        ((selectedQuad.bottomLeft - selectedQuad.topLeft).distance +
                (selectedQuad.bottomRight - selectedQuad.topRight).distance) /
            2.0;
    if (quadW < 320 || quadH < 200) {
      return null;
    }

    return DocumentCropper.rectifyCardQuad(
      image: decoded,
      parentDir: imageFile.parent.path,
      corners: selectedQuad,
      filePrefix: 'ktp_crop',
    );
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

  /// True when extracting [extractedNik] from [rawText] required replacing
  /// non-digit ambiguous OCR characters (such as O/o -> 0, I/i/l/L/| -> 1).
  static bool _didNikRequireCharNormalization(
      String rawText, String extractedNik) {
    final withoutLabel = rawText.removeKtpLabelPrefix();
    final digitsWithoutNormalization =
        withoutLabel.replaceAll(RegExp(r'[^0-9]'), '');
    return digitsWithoutNormalization != extractedNik;
  }

  /// Validates `DD-MM-YYYY` calendar correctness and rejects future birth dates.
  static bool _isValidBirthDate(String? value) {
    if (value == null) return false;
    final match = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(value.trim());
    if (match == null) return false;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    if (year < 1900 || month < 1 || month > 12 || day < 1) return false;
    final bool isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
    final daysInMonth = [
      0,
      31,
      isLeap ? 29 : 28,
      31,
      30,
      31,
      30,
      31,
      31,
      30,
      31,
      30,
      31,
    ];
    if (day > daysInMonth[month]) return false;
    final parsed = DateTime(year, month, day);
    return !parsed.isAfter(DateTime.now());
  }

  /// Critical identity and administrative address fields required for automated
  /// Dukcapil submission without manual review.
  static const Set<String> _criticalDukcapilFields = {
    'nik',
    'name',
    'placeBirth',
    'birthDay',
    'gender',
    'address',
    'subDistrict',
    'district',
    'city',
    'province',
  };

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
      (m) =>
          '${m.group(1)!.padLeft(2, '0')}-${m.group(2)!.padLeft(2, '0')}-${m.group(3)}',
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

  /// Normalizes gender OCR values against valid Indonesian KTP values (`LAKI-LAKI`, `PEREMPUAN`).
  static ({String? value, bool repaired}) _normalizeGender(String raw) {
    final cleaned = raw
        .split(RegExp(r'gol\.?\s*darah', caseSensitive: false))
        .first
        .removeKtpLabelPrefix()
        .cleanKtpValue()
        .replaceAll(RegExp(r'[–—_]'), '-')
        .replaceAll(RegExp(r'\s*-\s*'), '-')
        .toUpperCase()
        .trim();
    if (cleaned.isEmpty) return (value: null, repaired: false);
    if (cleaned == 'LAKI-LAKI') return (value: 'LAKI-LAKI', repaired: false);
    if (cleaned == 'PEREMPUAN') return (value: 'PEREMPUAN', repaired: false);

    final compact = cleaned.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compact == 'LAKILAKI' ||
        compact == 'LAKLAKI' ||
        compact == 'LAKIHLAKI' ||
        compact == 'LAKHLAK' ||
        compact == 'HAKEAK' ||
        compact == 'LAKLAK' ||
        compact == 'LAKILAK' ||
        compact == 'LAK1LAKI' ||
        compact == 'LAKILAK1' ||
        compact == '1AKILAKI' ||
        cleaned.contains('LAKI') ||
        cleaned.contains('LAK-LAKI')) {
      return (value: 'LAKI-LAKI', repaired: true);
    }
    if (compact == 'PEREMPUAN' ||
        compact == 'REMPUAN' ||
        compact == 'PEREMPUAM' ||
        compact == 'PRMPUAN' ||
        cleaned.contains('PEREMPUAN') ||
        cleaned.contains('REMPUAN')) {
      return (value: 'PEREMPUAN', repaired: true);
    }
    final fuzzy = cleaned.correctWord(_expectedWords[_genderKey]!);
    if (fuzzy != null && cleaned.similarityTo(fuzzy) >= 0.65) {
      return (value: fuzzy, repaired: true);
    }
    return (value: null, repaired: false);
  }

  /// Normalizes marital status OCR text without flipping BELMKAWIN / BEL LMKAWIN into KAWIN.
  static String? _normalizeMarital(String raw) {
    final cleaned =
        raw.removeKtpLabelPrefix().cleanKtpValue().toUpperCase().trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.contains('BEKERJA') || cleaned.contains('PEKERJAAN')) {
      return null;
    }

    if (cleaned.contains('BELUM KAWIN') ||
        cleaned.contains('BELUMKAWIN') ||
        cleaned.contains('BELUM KAW') ||
        RegExp(r'\b(BELUM|BELM|BEL\s*LM|BLM)\s*KAW').hasMatch(cleaned) ||
        (cleaned.contains('BELUM') && !cleaned.contains('BEKERJA'))) {
      return 'BELUM KAWIN';
    }
    if (cleaned.contains('CERAI MATI')) return 'CERAI MATI';
    if (cleaned.contains('CERAI HIDUP')) return 'CERAI HIDUP';

    // Guard: never fall back to KAWIN when preceded by BEL/BELM/BLM prefix typo
    if (RegExp(r'\b(?:BEL|BELM|BLM)\w{0,3}\s*KAW').hasMatch(cleaned)) {
      return null;
    }
    if (RegExp(r'\bKAWIN\b').hasMatch(cleaned)) {
      return 'KAWIN';
    }

    final fuzzy = cleaned.correctWord(_expectedWords[_maritalKey]!);
    if (fuzzy != null && cleaned.similarityTo(fuzzy) >= 0.72) {
      return fuzzy;
    }
    return null;
  }

  /// Estimates 2D KTP layout anchors (value column X and identity text column max X)
  /// to reject right-side photo/signature noise and colon-offset artifacts.
  static ({
    double? valueColumnLeft,
    double? textColumnMaxRight,
    double? maxCardBottom
  }) _estimateKtpLayout(RecognizedText recognizedText) {
    final List<double> labelLefts = [];
    final List<double> labelHeights = [];
    final List<double> valueLefts = [];
    double? maxAnchorBottom;

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final raw = line.text.trim();
        if (raw.isEmpty) continue;
        final lower = raw.toLowerCase();
        final bool isLabelLine = RegExp(
          r'^(nik|nama|tempat|tgl|jenis\s*kelamin|alamat|rt\s*/?\s*rw|rtrw|rtbw|kel\s*/?\s*desa|kelurahan|kecamatan|kecamalan|agama|status|pekerjaan|pekeriaan|kewarganegaraan|kewarga|berlaku)',
        ).hasMatch(lower);

        if (isLabelLine) {
          labelLefts.add(line.boundingBox.left);
          final h = line.boundingBox.height;
          if (h >= 6.0 && h <= 200.0) {
            labelHeights.add(h);
          }
          if (maxAnchorBottom == null ||
              line.boundingBox.bottom > maxAnchorBottom) {
            maxAnchorBottom = line.boundingBox.bottom;
          }

          // Collect inline value left X when label and value are separated TextLines
          if (raw.removeKtpLabelPrefix().isEmpty) {
            final inline = recognizedText.findInlineLines(line);
            if (inline.isNotEmpty) {
              // Prefer the main multi-character value token (skip single-char colon token)
              final valueTok =
                  inline.length >= 2 && inline.first.text.trim().length == 1
                      ? inline[1]
                      : inline.first;
              valueLefts.add(valueTok.boundingBox.left);
            }
          }
        }
      }
    }

    double? valueColumnLeft;
    if (valueLefts.isNotEmpty) {
      valueLefts.sort();
      valueColumnLeft = valueLefts[valueLefts.length ~/ 2];
    }

    double? textColumnMaxRight;
    if (labelLefts.length >= 3 && labelHeights.isNotEmpty) {
      labelLefts.sort();
      labelHeights.sort();
      final minLabelLeft = labelLefts.first;
      final medianH = labelHeights[labelHeights.length ~/ 2];
      final estimatedTextWidth = medianH * 25.0;
      final double minFromValue =
          (valueColumnLeft ?? minLabelLeft) + medianH * 14.0;
      textColumnMaxRight = max(minLabelLeft + estimatedTextWidth, minFromValue);
    }

    return (
      valueColumnLeft: valueColumnLeft,
      textColumnMaxRight: textColumnMaxRight,
      maxCardBottom: maxAnchorBottom,
    );
  }

  static bool _isOutsideTextColumn(
    TextLine line,
    ({
      double? valueColumnLeft,
      double? textColumnMaxRight,
      double? maxCardBottom
    }) layout,
  ) {
    if (layout.textColumnMaxRight != null &&
        line.boundingBox.left > layout.textColumnMaxRight!) {
      return true;
    }
    if (layout.maxCardBottom != null &&
        line.boundingBox.height > 0 &&
        line.boundingBox.top >
            layout.maxCardBottom! + line.boundingBox.height * 4.5) {
      return true;
    }
    return false;
  }

  static final RegExp _ktpHeaderOrLabelKeywordRegex = RegExp(
    r'\b(PROVINSI|DAERAH\s+ISTIMEWA|KABUPATEN|KOTA\s+(?:ADM|ADMINISTRASI|JAKARTA|BANDUNG|SURABAYA|MEDAN|BEKASI|DEPOK|TANGERANG|BOGOR|SEMARANG|MAKASSAR|PALEMBANG|MALANG|SOLO|SURAKARTA|YOGYAKARTA|DENPASAR|BALIKPAPAN|SAMARINDA|BANJARMASIN|PONTIANAK|PADANG|PEKANBARU|BATAM|MANADO)|REPUBLIK\s+INDONESIA|NIK|NAMA|TEMPAT|TEMPATAG|TEMPATFGL|TEMPATAGL|TGL|LAHIR|JENIS|KELAMIN|GOL\.?\s*DARAH|DARAH|ALAMAT|RT\s*\/?\s*RW|RTRW|RTRWE|RTBW|KEL\s*\/?\s*DESA|KELURAHAN|DESA|KECAMATAN|KECAMALAN|KECANATAN|AGAMA|STATUS|PERKAWINAN|PEKERJAAN|PEKERIAAN|KEWARGANEGARAAN|KEWARGA|BERLAKU|HINGGA|SEUMUR|HIDUP)\b',
  );

  static bool _isDisqualifiedNameValue(String value) {
    final upper = value.toUpperCase().trim();
    if (upper.length < 2 || upper == 'NAMA') return true;
    if (upper.toNikCandidate() != null || RegExp(r'^\d+$').hasMatch(upper)) {
      return true;
    }
    return _ktpHeaderOrLabelKeywordRegex.hasMatch(upper) ||
        RegExp(r'^PROVINSI\b|^KABUPATEN\b|^KOTA\b').hasMatch(upper);
  }

  static bool _isDisqualifiedPlaceBirthValue(String value) {
    final upper = value.toUpperCase().trim();
    if (upper.isEmpty ||
        upper == 'LAHIR' ||
        upper == 'LAHI' ||
        upper == 'AG LAHIR' ||
        upper == 'GL' ||
        upper == 'IGL' ||
        upper == 'TGL' ||
        upper.contains('TAL LAHIR') ||
        upper.contains('VTAL LAHIR')) {
      return true;
    }
    if (upper.toNikCandidate() != null ||
        RegExp(r'^\d{5,}$').hasMatch(upper.replaceAll(RegExp(r'[^0-9]'), '')) &&
            RegExp(r'^\d+$').hasMatch(upper)) {
      return true;
    }
    final compactGender = upper.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compactGender == 'LAKILAKI' ||
        compactGender == 'LAKELAKI' ||
        compactGender == 'LAKHLAKI' ||
        compactGender == 'LAKLAK' ||
        compactGender == 'PEREMPUAN' ||
        compactGender == 'REMPUAN') {
      return true;
    }
    return _ktpHeaderOrLabelKeywordRegex.hasMatch(upper);
  }

  static bool _isDisqualifiedAddressValue(
    String value, {
    String? province,
    String? city,
    String? district,
    String? subDistrict,
  }) {
    final upper = value.toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (upper.length < 3) return true;
    if (upper.toNikCandidate() != null ||
        RegExp(r'^\d{10,}$').hasMatch(upper)) {
      return true;
    }
    if (RegExp(r'^(PROVINSI|DAERAH\s+ISTIMEWA|KABUPATEN|KOTA|REPUBLIK)\b')
        .hasMatch(upper)) {
      return true;
    }
    if (province != null &&
        province.trim().isNotEmpty &&
        upper.contains(province.toUpperCase().trim())) {
      return true;
    }
    if (city != null &&
        city.trim().isNotEmpty &&
        upper == city.toUpperCase().trim()) {
      return true;
    }
    if (subDistrict != null &&
        subDistrict.trim().isNotEmpty &&
        upper == subDistrict.toUpperCase().trim()) {
      return true;
    }
    if (district != null &&
        district.trim().isNotEmpty &&
        upper == district.toUpperCase().trim()) {
      return true;
    }
    if (_ktpHeaderOrLabelKeywordRegex.hasMatch(upper)) {
      return true;
    }
    final compactGender = upper.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compactGender == 'LAKILAKI' ||
        compactGender == 'LAKELAKI' ||
        compactGender == 'PEREMPUAN') {
      return true;
    }
    return false;
  }

  static bool _isDisqualifiedSubDistrictValue(String value) {
    final upper = value.toUpperCase().trim();
    if (upper.length < 3) return true;
    if (upper.toNikCandidate() != null || RegExp(r'^\d+$').hasMatch(upper)) {
      return true;
    }
    if (upper.parseRtRwCandidate() != null ||
        RegExp(r'\d{1,2}[\-\/\.]\d{1,2}[\-\/\.]\d{4}').hasMatch(upper)) {
      return true;
    }
    final compact = upper.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (compact.contains('LAKILAKI') ||
        compact.contains('LAKELAKI') ||
        compact.contains('PEREMPUAN')) {
      return true;
    }
    final lower = upper.toLowerCase();
    if (lower.startsWith('kel') ||
        lower.startsWith('kev') ||
        lower.startsWith('desa') ||
        lower.startsWith('tempat')) {
      return true;
    }
    return _ktpHeaderOrLabelKeywordRegex.hasMatch(upper);
  }

  /// Evaluates a candidate [name] string near a `Nama` label for plausibility.
  static int _scoreNameCandidate(
    String cleanedName, {
    required bool startsWithLabel,
    required bool alignedWithValueCol,
    required double? lineConfidence,
    required bool outsideTextCol,
  }) {
    if (_isDisqualifiedNameValue(cleanedName)) return -10000;
    final upper = cleanedName.toUpperCase().trim();
    int score = 0;
    if (startsWithLabel) score += 30;
    if (alignedWithValueCol) score += 20;
    if (!outsideTextCol) score += 25;
    final words = upper.split(' ').where((w) => w.isNotEmpty).toList();
    if (words.length >= 2) score += 15;
    if (words.isNotEmpty && words.first.length >= 2) score += 10;
    if (words.isNotEmpty && words.first.length == 1) score -= 10;
    if (lineConfidence != null) {
      score += (lineConfidence * 20).round();
    }
    return score;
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
    int bestNameScore = -10000;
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
    String? fallbackCity;
    String? religion;
    String? marital;
    String? occupation;
    String? nationality;
    String? validUntil;
    String? bloodType;

    final layout = _estimateKtpLayout(recognizedText);
    final Map<String, double> ocrLineConfidences = {};
    final Set<String> repairedFields = {};
    final Set<String> fallbackDerivedFields = {};
    final Set<String> ambiguousFields = {};

    void recordLineConfidence(String fieldKey, TextLine line,
        [List<TextLine>? inline]) {
      final List<double> vals = [];
      if (inline != null && inline.isNotEmpty) {
        for (final l in inline) {
          if (l.confidence != null && l.confidence! > 0) {
            vals.add(l.confidence!);
          }
        }
      } else if (line.confidence != null && line.confidence! > 0) {
        vals.add(line.confidence!);
      }
      if (vals.isNotEmpty) {
        final avg = vals.reduce((a, b) => a + b) / vals.length;
        ocrLineConfidences[fieldKey] = avg.clamp(0.0, 1.0);
      }
    }

    if (kDebugMode) {
      print('Result text: ${recognizedText.text}');
    }

    // Iterate over text blocks and lines to extract information.
    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final String text = line.text;
        final String lowerText = text.toLowerCase();
        final bool outsideTextCol = _isOutsideTextColumn(line, layout);

        // Extract Province.
        if (province == null && lowerText.contains('provinsi')) {
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'provinsi',
                valueColumnLeft: layout.valueColumnLeft,
              ) ??
              recognizedText.findAndClean(line, 'provinsi');
          if (lineText != null && lineText.isNotEmpty) {
            String p = lineText.removeKtpLabelPrefix().cleanKtpValue();
            p = p.replaceFirst(
                RegExp(r'^provinsi\s*', caseSensitive: false), '');
            province = p.toUpperCase().trim();
            recordLineConfidence('province', line);
          }
          if (kDebugMode) {
            print('Text: $text');
            print('Line Text: $lineText');
          }
        }

        // Extract City (prefer upper/in-column city over bottom-right signature city).
        final cityCandidate = _extractCityCandidate(text);
        if (cityCandidate != null) {
          if (!outsideTextCol && city == null) {
            city = cityCandidate;
            recordLineConfidence('city', line);
            if (kDebugMode) {
              print('City extracted: $city from $text');
            }
          } else {
            fallbackCity ??= cityCandidate;
          }
        }

        // Extract NIK (Identity Number).
        if (!outsideTextCol) {
          final candidate = text.toNikCandidate();
          if (candidate != null && _preferNik(nik, candidate)) {
            nik = candidate;
            if (_didNikRequireCharNormalization(text, candidate)) {
              repairedFields.add('nik');
            }
            recordLineConfidence('nik', line);
          } else if (lowerText.contains('nik')) {
            final inlineLines = recognizedText.findInlineLines(
              line,
              maxRight: layout.textColumnMaxRight,
            );
            final lineText = recognizedText.findKtpFieldValue(
                  line,
                  'NIK',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findAndClean(line, 'NIK');
            final extractedNik = lineText?.toNikCandidate() ??
                lineText?.filterNumbersOnly().removeAlphabet();
            if (extractedNik != null &&
                extractedNik.length == 16 &&
                _preferNik(nik, extractedNik)) {
              nik = extractedNik;
              if (lineText != null &&
                  _didNikRequireCharNormalization(lineText, extractedNik)) {
                repairedFields.add('nik');
              }
              recordLineConfidence('nik', line, inlineLines);
            }
          }
        }

        // Extract Name (evaluate candidates by position relative to Nama label, alignment & confidence).
        if (!outsideTextCol &&
            (lowerText.startsWith('nama') ||
                RegExp(r'\bnama\b').hasMatch(lowerText))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final bool skippedLeadingColonNoise = inlineLines.length >= 2 &&
              layout.valueColumnLeft != null &&
              inlineLines.first.text.trim().length == 1 &&
              inlineLines.first.boundingBox.left <
                  layout.valueColumnLeft! - 8.0 &&
              inlineLines[1].boundingBox.left >= layout.valueColumnLeft! - 10.0;

          final lineText = recognizedText.findKtpFieldValue(
                line,
                'nama',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'nama') ??
              text.cleanse('nama');
          final cleanedName = lineText.cleanKtpName();
          if (cleanedName.isNotEmpty) {
            final bool alignedWithValueCol = layout.valueColumnLeft == null ||
                (inlineLines.isNotEmpty &&
                    inlineLines.last.boundingBox.left >=
                        layout.valueColumnLeft! - 24.0) ||
                lowerText.startsWith('nama');
            final candScore = _scoreNameCandidate(
              cleanedName,
              startsWithLabel: lowerText.trim().startsWith('nama'),
              alignedWithValueCol: alignedWithValueCol,
              lineConfidence: inlineLines.isNotEmpty
                  ? inlineLines.last.confidence
                  : line.confidence,
              outsideTextCol: outsideTextCol,
            );
            if (candScore >= 0 && candScore > bestNameScore) {
              bestNameScore = candScore;
              name = cleanedName;
              recordLineConfidence('name', line, inlineLines);
              if (skippedLeadingColonNoise) {
                ambiguousFields.add('name');
              }
            }
          }
          if (kDebugMode) {
            print('Text: $text');
            print('Name Candidate: $name');
          }
        }

        // Extract Place and Date of Birth (strictly anchored to Tempat/Tgl Lahir).
        if (!outsideTextCol &&
            (placeBirth == null || birthDay == null) &&
            (lowerText.contains('tempat') ||
                lowerText.contains('lahir') ||
                (lowerText.contains('tgl') &&
                    !lowerText.contains('berlaku')))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final bool sameLineHasBirthData =
              text.toBirthDateCandidate() != null || text.contains(',');
          final String cleanedSelf =
              text.removeKtpLabelPrefix().cleanKtpValue();
          final bool sameLineHasGluedPlace = sameLineHasBirthData ||
              (cleanedSelf.length < text.trim().length &&
                  cleanedSelf.isNotEmpty);
          String lineText = (sameLineHasGluedPlace
                  ? cleanedSelf
                  : (recognizedText.findKtpFieldValue(
                        line,
                        'tempat/tgl lahir',
                        valueColumnLeft: layout.valueColumnLeft,
                        maxRight: layout.textColumnMaxRight,
                      ) ??
                      recognizedText.findKtpFieldValue(
                        line,
                        'tempattgl lahir',
                        valueColumnLeft: layout.valueColumnLeft,
                        maxRight: layout.textColumnMaxRight,
                      ) ??
                      recognizedText.findAndClean(line, 'tempat/tgl lahir') ??
                      recognizedText.findAndClean(line, 'tempattgl lahir') ??
                      recognizedText.findAndClean(line, 'tempat/tgl') ??
                      recognizedText.findAndClean(line, 'tempat tgl lahir') ??
                      recognizedText.findAndClean(line, 'tempat lahir') ??
                      text))
              .removeKtpLabelPrefix()
              .cleanKtpValue();

          final dateCandidate =
              lineText.toBirthDateCandidate() ?? text.toBirthDateCandidate();
          if (dateCandidate != null) {
            birthDay ??= dateCandidate;
            recordLineConfidence('birthDay', line, inlineLines);
          }

          String rawPlace = lineText;
          if (dateCandidate != null) {
            rawPlace = rawPlace
                .replaceAll(
                    RegExp(
                        r'\d{1,2}[\-\/\.]\d{1,2}[\-\/\.\s]\d{4}|\d{1,2}[\-\/\.\s]\d{1,2}[\-\/\.]\d{4}'),
                    '')
                .replaceAll(',', '')
                .trim();
          } else {
            final List<String> splitBirth = rawPlace.split(',');
            if (splitBirth.isNotEmpty) {
              rawPlace = splitBirth[0];
              if (splitBirth.length > 1) {
                final splitDate = splitBirth[1].toBirthDateCandidate();
                if (splitDate != null) {
                  birthDay ??= splitDate;
                  recordLineConfidence('birthDay', line, inlineLines);
                }
              }
            }
          }

          // Bersihkan sisa-sisa label OCR typo seperti "/TAL LAHIR", "VTAL LAHIR", "GL LAHIR", "QL LAHIRP", "GILAHIR", "GLAHI", "TGL LAHIR", "LAHIR"
          // Catatan: 'gi'/'gl' tanpa 'lahir'/'lahi' hanya dihapus jika diikuti pemisah agar kota seperti GIANYAR/GLAGAH tidak terpotong.
          rawPlace = rawPlace
              .replaceFirst(
                  RegExp(
                      r'^[\/\\\:\s\.\-]*(?:vtal|vial|vital|tal|tgilahir|tglahir|tgilahi|tglahi|gilahir|glahir|gilahi|glahi|qgl|qil|ql|igl|tgl|tgi|tempat|lahir|tgllahir|tempat\/tgl|(?:gi|gl)(?=[\s\.\:\/\-–]))+[\s\.\:\/\-–]*(?:lahir[pP\:\.\-\s]*|lahi[pP\:\.\-\s]*)?[\s\.\:\/\-–pP]*',
                      caseSensitive: false),
                  '')
              .trim();
          // Tangani jika kata 'lahir', 'tgilahir', 'gilahir', 'glahi', atau 'lahil' masih menempel di awal kata tempat lahir
          rawPlace = rawPlace
              .replaceFirst(
                  RegExp(
                      r'^(?:tgilahir|tglahir|tgilahi|tglahi|gilahir|glahir|gilahi|glahi|lahil|lahir|lahi)[pP\s\.\:]*',
                      caseSensitive: false),
                  '')
              .trim();

          // Validasi agar bukan hanya sisa kata "LAHIR" atau "TAL LAHIR"
          var cleanCandidate = rawPlace.cleanKtpValue().toUpperCase();
          // Strip isolated trailing single-digit artifact only when a birth date was also present on the same row
          if (dateCandidate != null &&
              RegExp(r'^[A-Z][A-Z\s\.\-]{2,}\s+\d$').hasMatch(cleanCandidate)) {
            cleanCandidate =
                cleanCandidate.replaceFirst(RegExp(r'\s+\d$'), '').trim();
            ambiguousFields.add('placeBirth');
          }
          if (!_isDisqualifiedPlaceBirthValue(cleanCandidate)) {
            placeBirth = cleanCandidate;
            recordLineConfidence('placeBirth', line, inlineLines);
          }

          if (kDebugMode) {
            print('Birth info place: $placeBirth, date: $birthDay');
          }
        }

        // Extract Gender & Golongan Darah.
        if (!outsideTextCol &&
            (lowerText.contains('jenis kelamin') ||
                (lowerText.contains('jenis') &&
                    lowerText.contains('kelamin')) ||
                lowerText.contains('kelamin') ||
                lowerText.contains('laki') ||
                lowerText.contains('lak-laki') ||
                lowerText.contains('lak laki') ||
                lowerText.contains('perempuan') ||
                lowerText.contains('rempuan') ||
                lowerText.contains('gol. darah') ||
                lowerText.contains('gol darah') ||
                lowerText.contains('darah'))) {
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
            final inlineLines = recognizedText.findInlineLines(
              line,
              maxRight: layout.textColumnMaxRight,
            );
            final String lineText = recognizedText.findKtpFieldValue(
                  line,
                  'jenis kelamin',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findAndClean(line, 'jenis kelamin') ??
                text;

            final normalizedGender = _normalizeGender(lineText);
            if (normalizedGender.value != null) {
              gender = normalizedGender.value;
              if (normalizedGender.repaired) {
                repairedFields.add('gender');
              }
              recordLineConfidence('gender', line, inlineLines);
            }

            if (kDebugMode) {
              print('Gender Line Text: $lineText -> $gender');
            }
          }
        }

        // Extract Address (preserving Roman numerals and checking next-row continuation).
        if (!outsideTextCol &&
            address == null &&
            (lowerText.startsWith('alamat') ||
                lowerText.contains('alamat') ||
                lowerText.startsWith('alamal') ||
                lowerText.startsWith('ala'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'alamat',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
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
              !_isDisqualifiedAddressValue(
                cleaned,
                province: province,
                city: city,
                district: district,
                subDistrict: subDistrict,
              )) {
            // Cek apakah baris alamat berlanjut ke baris tepat di bawahnya sebelum RT/RW / Kel/Desa
            final anchorLine = inlineLines.isNotEmpty ? inlineLines.last : line;
            final contLine = recognizedText.findNextRowValue(
              anchorLine,
              valueColumnLeft: layout.valueColumnLeft,
              maxRight: layout.textColumnMaxRight,
            );
            if (contLine != null) {
              final contClean = contLine.text.cleanKtpValue();
              final contUpper = contClean.toUpperCase();
              final bool looksLikeRtRwNoise = contClean.parseRtRwCandidate() !=
                      null ||
                  contClean.parseRtRwPartial() != null ||
                  RegExp(r'^[\#\*\-\.\:\|\s]*\d{3,6}\b').hasMatch(contUpper) ||
                  RegExp(r'\d{1,3}\s*[\/\\\|\:\-\.#]\s*\d{1,3}')
                      .hasMatch(contUpper) ||
                  RegExp(r'^[\#\|\/\-\:\.]+\s*\d+').hasMatch(contUpper);
              final bool isDisqualifiedCont = _isDisqualifiedAddressValue(
                    contClean,
                    province: province,
                    city: city,
                    district: district,
                    subDistrict: subDistrict,
                  ) ||
                  contUpper == cleaned.toUpperCase() ||
                  cleaned.toUpperCase().contains(contUpper);
              if (contClean.isNotEmpty &&
                  !looksLikeRtRwNoise &&
                  !isDisqualifiedCont &&
                  contClean.toBirthDateCandidate() == null) {
                cleaned = '$cleaned $contClean'
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .trim();
              }
            }
            address = cleaned;
            recordLineConfidence('address', line, inlineLines);
          }
          if (kDebugMode) {
            print('Address text: $text');
            print('Address extracted: $address');
          }
        }

        // Extract RT/RW.
        if (!outsideTextCol &&
            (rt == null || rw == null) &&
            ((lowerText.contains('rt') &&
                    (lowerText.contains('rw') || lowerText.contains('bw'))) ||
                lowerText.contains('rtbw') ||
                lowerText.contains('rtrw') ||
                lowerText.contains('rt/rw'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          String? lineText = recognizedText.findKtpFieldValue(
                line,
                'RT/RW',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findKtpFieldValue(
                line,
                'RTRW',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findKtpFieldValue(
                line,
                'RTBW',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'RTRW') ??
              recognizedText.findAndClean(line, 'RT/RW') ??
              recognizedText.findAndClean(line, 'RTBW') ??
              text;

          final candidate =
              lineText.parseRtRwCandidate() ?? text.parseRtRwCandidate();
          if (candidate != null) {
            rt = candidate['rt'];
            rw = candidate['rw'];
            recordLineConfidence('rtRw', line, inlineLines);
          } else {
            final partial =
                lineText.parseRtRwPartial() ?? text.parseRtRwPartial();
            if (partial != null) {
              rt ??= partial['rt'];
              if (_isValidRtRwPart(partial['rw'])) {
                rw ??= partial['rw'];
              }
              recordLineConfidence('rtRw', line, inlineLines);
            }
          }
          if (kDebugMode) {
            print('RT/RW extracted: $rt / $rw from $lineText');
          }
        }

        // Extract Sub-District (Kel/Desa).
        if (!outsideTextCol &&
            subDistrict == null &&
            (lowerText.contains('desa') ||
                lowerText.contains('kel') ||
                lowerText.contains('kel/desa') ||
                lowerText.contains('kelurahan') ||
                lowerText.contains('kevdesa') ||
                lowerText.contains('kev/desa'))) {
          if (!lowerText.contains('kelamin')) {
            final inlineLines = recognizedText.findInlineLines(
              line,
              maxRight: layout.textColumnMaxRight,
            );
            final lineText = recognizedText.findKtpFieldValue(
                  line,
                  'kel/desa',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findKtpFieldValue(
                  line,
                  'kelurahan',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findKtpFieldValue(
                  line,
                  'kevdesa',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findKtpFieldValue(
                  line,
                  'kev/desa',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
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

              if (!_isDisqualifiedSubDistrictValue(cleanedSub)) {
                subDistrict = cleanedSub.toUpperCase();
                recordLineConfidence('subDistrict', line, inlineLines);
              }
            }
            if (kDebugMode) {
              print('SubDistrict extracted: $subDistrict from $lineText');
            }
          }
        }

        // Extract District (Kecamatan).
        if (!outsideTextCol &&
            district == null &&
            (lowerText.contains('kecamatan') ||
                lowerText.contains('kecamalan') ||
                lowerText.contains('kecanatan') ||
                lowerText.trim().startsWith('kec.') ||
                lowerText.trim().startsWith('kec '))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'kecamatan',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'kecamatan') ??
              recognizedText.findAndClean(line, 'kecamalan') ??
              recognizedText.findAndClean(line, 'kecanatan') ??
              recognizedText.findAndClean(line, 'kec.') ??
              text.cleanse('kecamatan');

          String cleanedDistrict =
              lineText.removeKtpLabelPrefix().cleanKtpValue();
          // Tangani jika label "KECAMATAN" atau typo "KECAMALAN"/"KECANATAN" menempel dengan nilai kata di depannya
          cleanedDistrict = cleanedDistrict.replaceFirst(
              RegExp(r'^(kecamatan|kecamalan|kecanatan|kec)[\s\.\:\=]*',
                  caseSensitive: false),
              '');
          if (cleanedDistrict.isNotEmpty &&
              cleanedDistrict.toLowerCase() != 'kecamatan' &&
              cleanedDistrict.toLowerCase() != 'kecamalan' &&
              cleanedDistrict.toLowerCase() != 'kecanatan') {
            district = cleanedDistrict.toUpperCase();
            recordLineConfidence('district', line, inlineLines);
          }
          if (kDebugMode) {
            print('District extracted: $district from $lineText');
          }
        }

        // Extract Religion.
        if (!outsideTextCol &&
            religion == null &&
            (lowerText.contains('agama') || lowerText.contains('gama'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'agama',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'agama');
          if (lineText != null) {
            religion = lineText
                .removeKtpLabelPrefix()
                .cleanKtpValue()
                .correctWord(_expectedWords[_religionKey]!);
            if (religion != null) {
              recordLineConfidence('religion', line, inlineLines);
            }
          }
          if (kDebugMode) {
            print('Religion extracted: $religion from $lineText');
          }
        }

        // Extract Marital Status.
        if (!outsideTextCol &&
            marital == null &&
            (lowerText.contains('perkawinan') ||
                lowerText.contains('status'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'status perkawinan',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'status perkawinan') ??
              recognizedText.findAndClean(line, 'perkawinan') ??
              text;
          marital = _normalizeMarital(lineText);
          if (marital != null) {
            recordLineConfidence('marital', line, inlineLines);
          }
          if (kDebugMode) {
            print('Marital extracted: $marital from $lineText');
          }
        }

        // Extract Occupation.
        if (!outsideTextCol &&
            occupation == null &&
            (lowerText.contains('pekerjaan') ||
                lowerText.contains('pekeriaan') ||
                lowerText.contains('kerjaan'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'pekerjaan',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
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
                recordLineConfidence('occupation', line, inlineLines);
              }
            }
          }
          if (kDebugMode) {
            print('Occupation extracted: $occupation from $lineText');
          }
        }

        // Extract Nationality.
        if (!outsideTextCol &&
            nationality == null &&
            (lowerText.contains('kewarganegaraan') ||
                lowerText.contains('kewarga') ||
                lowerText.contains('warganegara'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          final lineText = recognizedText.findKtpFieldValue(
                line,
                'kewarganegaraan',
                valueColumnLeft: layout.valueColumnLeft,
                maxRight: layout.textColumnMaxRight,
              ) ??
              recognizedText.findAndClean(line, 'kewarganegaraan') ??
              recognizedText.findAndClean(line, 'kewarga');
          if (lineText != null) {
            nationality = _normalizeNationality(lineText);
            if (nationality != null) {
              recordLineConfidence('nationality', line, inlineLines);
            }
          }
          if (kDebugMode) {
            print('Nationality extracted: $nationality from $lineText');
          }
        }

        // Extract Valid Until date.
        if (!outsideTextCol &&
            validUntil == null &&
            (lowerText.contains('berlaku') || lowerText.contains('hingga'))) {
          final inlineLines = recognizedText.findInlineLines(
            line,
            maxRight: layout.textColumnMaxRight,
          );
          if (text.toUpperCase().contains('SEUMUR')) {
            validUntil = 'SEUMUR HIDUP';
            recordLineConfidence('validUntil', line, inlineLines);
          } else {
            final lineText = recognizedText.findKtpFieldValue(
                  line,
                  'berlaku hingga',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                  allowNextRow: false,
                ) ??
                recognizedText.findKtpFieldValue(
                  line,
                  'hingga',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                  allowNextRow: false,
                ) ??
                recognizedText.findAndClean(line, 'berlaku hingga') ??
                recognizedText.findAndClean(line, 'berlaku');
            if (lineText != null) {
              validUntil = _normalizeValidUntil(lineText);
              if (validUntil != null) {
                recordLineConfidence('validUntil', line, inlineLines);
              }
            }
          }
          if (kDebugMode) {
            print('ValidUntil extracted: $validUntil');
          }
        }
      }
    }

    city ??= fallbackCity;

    // Heuristic fallbacks if label detection missed values present in the text
    if (validUntil == null || validUntil.isEmpty) {
      if (recognizedText.text.toUpperCase().contains('SEUMUR HIDUP') ||
          RegExp(r'\bSEUMUR\b').hasMatch(recognizedText.text.toUpperCase())) {
        validUntil = 'SEUMUR HIDUP';
        fallbackDerivedFields.add('validUntil');
      }
    }

    if (nationality == null || nationality.isEmpty) {
      final upperText = recognizedText.text.toUpperCase();
      if (RegExp(r'\b(WNI|WNE|WN1|WNL|INDONESIA)\b').hasMatch(upperText)) {
        nationality = 'WNI';
        fallbackDerivedFields.add('nationality');
      } else if (RegExp(r'\bWNA\b').hasMatch(upperText)) {
        nationality = 'WNA';
        fallbackDerivedFields.add('nationality');
      }
    }

    // 0. Fallback NIK scanning across all lines SEBELUM dekode birthDay/gender dari NIK
    if (nik == null || nik.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final cand = line.text.toNikCandidate();
          if (cand != null) {
            nik = cand;
            if (_didNikRequireCharNormalization(line.text, cand)) {
              repairedFields.add('nik');
            }
            recordLineConfidence('nik', line);
            break;
          }
        }
        if (nik != null) break;
      }

      // Jika masih null, fallback scanning baris yang memiliki 16 digit menggunakan filterNumbersOnly legacy
      if (nik == null || nik.isEmpty) {
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            if (_isOutsideTextColumn(line, layout)) continue;
            final digits = line.text.filterNumbersOnly();
            if (digits.length == 16) {
              nik = digits;
              fallbackDerivedFields.add('nik');
              if (_didNikRequireCharNormalization(line.text, digits)) {
                repairedFields.add('nik');
              }
              recordLineConfidence('nik', line);
              break;
            }
          }
          if (nik != null) break;
        }
      }
    }

    // A valid NIK encodes birth date and gender; trust it as fallback over fuzzy text guesses.
    final String? validNik = (nik?.isPlausibleNik ?? false) ? nik : null;
    if (validNik != null) {
      final int nikDay = int.parse(validNik.substring(6, 8));
      if (gender == null || gender.isEmpty) {
        gender = nikDay > 40 ? 'PEREMPUAN' : 'LAKI-LAKI';
        fallbackDerivedFields.add('gender');
      }
      if (birthDay == null || birthDay.isEmpty) {
        final int yy = int.parse(validNik.substring(10, 12));
        final int century = 2000 + yy > DateTime.now().year ? 1900 : 2000;
        birthDay = '${(nikDay % 40).toString().padLeft(2, '0')}-'
            '${validNik.substring(8, 10)}-${century + yy}';
        fallbackDerivedFields.add('birthDay');
      }
    }

    if (gender == null || gender.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final norm = _normalizeGender(line.text);
          if (norm.value != null) {
            gender = norm.value;
            if (norm.repaired) repairedFields.add('gender');
            fallbackDerivedFields.add('gender');
            recordLineConfidence('gender', line);
            break;
          }
        }
        if (gender != null) break;
      }
    }

    if (religion == null || religion.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final upperLine = line.text.toUpperCase();
          if (RegExp(r'\b(KABUPATEN|KOTA|PROVINSI|BERLAKU|HINGGA)\b')
              .hasMatch(upperLine)) {
            continue;
          }
          for (final rel in _expectedWords[_religionKey]!) {
            if (RegExp('\\b${RegExp.escape(rel)}\\b').hasMatch(upperLine)) {
              religion = rel;
              fallbackDerivedFields.add('religion');
              break;
            }
          }
          if (religion != null) break;
          // Deteksi typo OCR agama berbasis batas kata agar tidak cocok dengan substring (misal KABUPATEN/HINGGA/BUDI)
          if (RegExp(
                  r'\b(1SLAM|ISTAM|ISTAME|1SAM|SLAM|SLAME|1SEAM|SEAM|ŞEAM|ISLA)\b')
              .hasMatch(upperLine)) {
            religion = 'ISLAM';
            fallbackDerivedFields.add('religion');
            break;
          } else if (RegExp(r'\b(KRISTEN|KR1STEN|KRIS)\b')
              .hasMatch(upperLine)) {
            religion = 'KRISTEN';
            fallbackDerivedFields.add('religion');
            break;
          } else if (RegExp(r'\b(KATOLIK|KATHOLIK)\b').hasMatch(upperLine)) {
            religion = 'KATOLIK';
            fallbackDerivedFields.add('religion');
            break;
          } else if (RegExp(r'\b(HINDU|H1NDU)\b').hasMatch(upperLine)) {
            religion = 'HINDU';
            fallbackDerivedFields.add('religion');
            break;
          } else if (RegExp(r'\b(BUDDHA|BUDHA)\b').hasMatch(upperLine)) {
            religion = 'BUDDHA';
            fallbackDerivedFields.add('religion');
            break;
          }
        }
        if (religion != null) break;
      }
    }

    if (occupation == null || occupation.isEmpty) {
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
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final upperLine = line.text.toUpperCase();
          if (RegExp(r'^(NAMA|ALAMAT|KEL|DESA|KECAMATAN|TEMPAT)\b')
              .hasMatch(upperLine.trim())) {
            continue;
          }
          for (final occ in commonOccupations) {
            if (upperLine.contains(occ)) {
              occupation = occ;
              fallbackDerivedFields.add('occupation');
              break;
            }
          }
          if (occupation != null) break;
          if (RegExp(r'\b(PELAJAR|MAHASISWA|PELAJAR/MAHASISWA)\b')
              .hasMatch(upperLine)) {
            occupation = 'PELAJAR/MAHASISWA';
            fallbackDerivedFields.add('occupation');
            break;
          } else if (RegExp(r'\bWIRASWASTA\b').hasMatch(upperLine)) {
            occupation = 'WIRASWASTA';
            fallbackDerivedFields.add('occupation');
            break;
          } else if (RegExp(r'\bKARYAWAN\b').hasMatch(upperLine)) {
            occupation = 'KARYAWAN SWASTA';
            fallbackDerivedFields.add('occupation');
            break;
          }
        }
        if (occupation != null) break;
      }
    }

    if (marital == null || marital.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final candMarital = _normalizeMarital(line.text);
          if (candMarital != null) {
            marital = candMarital;
            fallbackDerivedFields.add('marital');
            break;
          }
        }
        if (marital != null) break;
      }
    }

    // Post-processing fallback:
    // 1. Fallback Tanggal Lahir: HANYA dari baris berlabel Tempat/Tgl Lahir (bukan tanggal tanda tangan/berlaku hingga)
    if (birthDay == null || birthDay.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final lowerLine = line.text.toLowerCase();
          if (lowerLine.contains('berlaku') || lowerLine.contains('hingga')) {
            continue;
          }
          if (!lowerLine.contains('lahir') &&
              !lowerLine.contains('tempat') &&
              !lowerLine.contains('tgl')) {
            continue;
          }
          final candidate = line.text.toBirthDateCandidate();
          if (candidate != null) {
            birthDay = candidate;
            recordLineConfidence('birthDay', line);
            break;
          }
        }
        if (birthDay != null) break;
      }
    }

    // 2. Fallback Jenis Kelamin jika belum tertangkap
    if (gender == null || gender.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final norm = _normalizeGender(line.text);
          if (norm.value != null) {
            gender = norm.value;
            if (norm.repaired) repairedFields.add('gender');
            fallbackDerivedFields.add('gender');
            recordLineConfidence('gender', line);
            break;
          }
        }
        if (gender != null) break;
      }
    }

    // 2.5 Fallback Nama jika masih null
    if (name == null || name.isEmpty) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          final uLine = line.text.toUpperCase().trim();
          if (uLine.startsWith('NAMA') || RegExp(r'\bNAMA\b').hasMatch(uLine)) {
            final inlineLines = recognizedText.findInlineLines(
              line,
              maxRight: layout.textColumnMaxRight,
            );
            final cleaned = recognizedText.findKtpFieldValue(
                  line,
                  'nama',
                  valueColumnLeft: layout.valueColumnLeft,
                  maxRight: layout.textColumnMaxRight,
                ) ??
                recognizedText.findAndClean(line, 'nama') ??
                line.text.cleanse('nama');
            final cand = cleaned.cleanKtpName();
            if (cand.isNotEmpty && cand != 'NAMA') {
              name = cand;
              fallbackDerivedFields.add('name');
              recordLineConfidence('name', line, inlineLines);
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

    // 4. Fallback RT/RW dan Alamat scanning jika masih kosong (mengabaikan zona kanan & noise)
    bool isNonRtRwLine(String lineText) {
      final upperLine = lineText.toUpperCase();
      if (RegExp(r'\d{1,2}[\-\/\.\s]+\d{1,3}[\-\/\.\s]+(?:19|20)\d{2}')
              .hasMatch(upperLine) ||
          RegExp(r'\b(?:19|20)\d{2}\b').hasMatch(upperLine) ||
          upperLine.toBirthDateCandidate() != null) {
        return true;
      }
      return RegExp(
        r'\b(TEMPAT|LAHIR|TGL|BERLAKU|NIK|NAMA|AGAMA|PEKERJAAN|STATUS|KEWARGA|PROVINSI|KABUPATEN|KOTA|JL\.?|JALAN|BLOK|GOL|DARAH)\b',
      ).hasMatch(upperLine);
    }

    if (rt == null || rw == null) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          if (_isOutsideTextColumn(line, layout)) continue;
          if (isNonRtRwLine(line.text)) continue;
          final cand = line.text.parseRtRwCandidate();
          if (cand != null) {
            rt = cand['rt'];
            rw = cand['rw'];
            recordLineConfidence('rtRw', line);
            break;
          }
        }
        if (rt != null && rw != null) break;
      }

      if (rt == null && rw == null) {
        for (final block in recognizedText.blocks) {
          for (final line in block.lines) {
            if (_isOutsideTextColumn(line, layout)) continue;
            if (isNonRtRwLine(line.text)) continue;
            final partial = line.text.parseRtRwPartial();
            if (partial != null) {
              rt ??= partial['rt'];
              if (_isValidRtRwPart(partial['rw'])) {
                rw ??= partial['rw'];
              }
              recordLineConfidence('rtRw', line);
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
          if (_isOutsideTextColumn(line, layout)) continue;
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
            final bool matchesAddressKeyword = RegExp(
              r'\b(JL|JALAN|DUSUN|KAMPUNG|BLOK|GANG|DSN|KP|GG)\b',
            ).hasMatch(uLine);
            final bool alreadyUsedOtherField =
                (occupation != null && uLine == occupation.toUpperCase()) ||
                    (name != null && uLine == name.toUpperCase()) ||
                    (religion != null && uLine == religion.toUpperCase()) ||
                    (marital != null && uLine == marital.toUpperCase());
            if (matchesAddressKeyword && !alreadyUsedOtherField) {
              final val = line.text.removeKtpLabelPrefix().cleanKtpValue();
              if (val.isNotEmpty && !val.toUpperCase().startsWith('ALAMAT')) {
                address = val;
                fallbackDerivedFields.add('address');
                recordLineConfidence('address', line);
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
      ocrLineConfidences: ocrLineConfidences,
      repairedFields: repairedFields,
      fallbackDerivedFields: fallbackDerivedFields,
      extraNeedsVerification: ambiguousFields,
    );
  }

  /// Merges [primary] (e.g. tight card crop) with [fallback] (e.g. full original capture)
  /// so clipped edge fields such as RW, nationality, or city header can be recovered
  /// without discarding valid fields already extracted from the primary pass.
  static int _modelQualityRank(KtpModel m) {
    int rank = (m.confidenceScore * 100).round();
    if (m.isDukcapilReady) rank += 200;
    if (m.isStructurallyValid) rank += 100;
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
        KtpRegionData.provinces.values
            .contains(m.province!.toUpperCase().trim())) {
      rank += 10;
    }
    if (m.name != null &&
        m.name!.trim().isNotEmpty &&
        !_isDisqualifiedNameValue(m.name!)) {
      rank += 4;
    } else if (m.name != null && _isDisqualifiedNameValue(m.name!)) {
      rank -= 80;
    }
    if (m.placeBirth != null &&
        m.placeBirth!.trim().isNotEmpty &&
        !_isDisqualifiedPlaceBirthValue(m.placeBirth!)) {
      rank += 4;
    } else if (m.placeBirth != null &&
        _isDisqualifiedPlaceBirthValue(m.placeBirth!)) {
      rank -= 40;
    }
    if (m.address != null &&
        m.address!.trim().isNotEmpty &&
        !_isDisqualifiedAddressValue(m.address!)) {
      rank += 4;
    } else if (m.address != null && _isDisqualifiedAddressValue(m.address!)) {
      rank -= 80;
    }
    for (final v in [
      m.birthDay,
      m.gender,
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
  /// any missing fields from the remaining candidates using multi-pass arbitration.
  static KtpModel pickBestAndMerge(List<KtpModel> candidates) {
    if (candidates.isEmpty) return const KtpModel();
    final sorted = List<KtpModel>.from(candidates)
      ..sort((a, b) => _modelQualityRank(b).compareTo(_modelQualityRank(a)));
    var best = sorted.first;
    final Set<String> passConflicts = {};

    for (int i = 1; i < sorted.length; i++) {
      best = mergeModels(best, sorted[i]);
    }

    if (candidates.length >= 2) {
      // Multi-pass consensus for Name
      final Map<String, int> nameCounts = {};
      for (final c in candidates) {
        final n = c.name?.trim();
        if (n != null && n.isNotEmpty) {
          nameCounts[n] = (nameCounts[n] ?? 0) + 1;
        }
      }
      if (nameCounts.length > 1) {
        final rankedNames = nameCounts.entries.toList()
          ..sort((a, b) {
            final cmp = b.value.compareTo(a.value);
            if (cmp != 0) return cmp;
            return b.key.length.compareTo(a.key.length);
          });
        final top = rankedNames[0];
        final second = rankedNames[1];
        if (top.value > second.value) {
          if (best.name != top.key) {
            best = _reFinalizeWithOverrides(best, name: top.key);
          }
        } else {
          passConflicts.add('name');
        }
      }

      // Multi-pass completeness check for Address
      String? bestAddress = best.address;
      final Set<String> distinctBaseAddresses = {};
      for (final c in candidates) {
        final addr = c.address?.trim();
        if (addr != null && addr.isNotEmpty) {
          bestAddress = _pickMoreCompleteAddress(bestAddress, addr);
          distinctBaseAddresses.add(addr.toUpperCase());
        }
      }
      if (bestAddress != null && bestAddress != best.address) {
        best = _reFinalizeWithOverrides(best, address: bestAddress);
      } else if (distinctBaseAddresses.length > 1 &&
          bestAddress != null &&
          !distinctBaseAddresses.every((a) =>
              bestAddress!.toUpperCase().startsWith(a) ||
              a.startsWith(bestAddress.toUpperCase()))) {
        passConflicts.add('address');
      }

      // Prioritaskan SEUMUR HIDUP bila ditemukan di pass valid mana pun
      final hasSeumurHidup = candidates.any(
        (c) => c.validUntil?.toUpperCase().trim() == 'SEUMUR HIDUP',
      );
      if (hasSeumurHidup &&
          best.validUntil != null &&
          best.validUntil!.toUpperCase().trim() != 'SEUMUR HIDUP') {
        best = _reFinalizeWithOverrides(best, validUntil: 'SEUMUR HIDUP');
      }
    }

    if (passConflicts.isNotEmpty) {
      best = _reFinalizeWithOverrides(
        best,
        extraNeedsVerification: passConflicts,
        extraNotes: [
          if (passConflicts.contains('name'))
            'Peringatan: Kandidat nama berbeda antar pass OCR; perlu verifikasi',
          if (passConflicts.contains('address'))
            'Peringatan: Kandidat alamat berbeda antar pass OCR; perlu verifikasi',
        ],
      );
    }

    return best;
  }

  static String? _pickMoreCompleteAddress(String? a, String? b) {
    final bool aDisq = a == null || _isDisqualifiedAddressValue(a);
    final bool bDisq = b == null || _isDisqualifiedAddressValue(b);
    if (aDisq && bDisq) return null;
    if (aDisq) return b;
    if (bDisq) return a;
    final aUpper = a.toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    final bUpper = b.toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (aUpper == bUpper) return a;

    bool isCleanSuffixExtension(String longer, String shorter) {
      if (!longer.startsWith(shorter)) return false;
      final suffix = longer.substring(shorter.length).trim();
      if (suffix.isEmpty) return false;
      if (RegExp(
        r'\b(RT|RW|KEL|DESA|KECAMATAN|AGAMA|STATUS|PEKERJAAN|BERLAKU|NIK|NAMA)\b',
      ).hasMatch(suffix)) {
        return false;
      }
      if (RegExp(r'\d{2}[\-\/\.]\d{2}[\-\/\.]\d{4}').hasMatch(suffix)) {
        return false;
      }
      return true;
    }

    if (isCleanSuffixExtension(bUpper, aUpper)) return b;
    if (isCleanSuffixExtension(aUpper, bUpper)) return a;
    return a;
  }

  static List<String> _carryPersistentWarnings(List<String> notes) {
    return notes
        .where((n) =>
            n.startsWith('Peringatan: NIK hasil') ||
            n.startsWith('Peringatan: Tanggal lahir diisi') ||
            n.startsWith('Peringatan: Kandidat '))
        .toList();
  }

  static KtpModel _reFinalizeWithOverrides(
    KtpModel m, {
    String? name,
    String? address,
    String? validUntil,
    Set<String> extraNeedsVerification = const {},
    List<String> extraNotes = const [],
  }) {
    final mergedVerify = {
      ...m.fieldsNeedingVerification,
      ...extraNeedsVerification,
    };
    final carriedNotes = [
      ..._carryPersistentWarnings(m.validationNotes),
      ...extraNotes,
    ];
    return _finalizeModel(
      nik: m.nik,
      name: name ?? m.name,
      birthDay: m.birthDay,
      placeBirth: m.placeBirth,
      gender: m.gender,
      address: address ?? m.address,
      rt: m.rt,
      rw: m.rw,
      subDistrict: m.subDistrict,
      district: m.district,
      province: m.province,
      city: m.city,
      religion: m.religion,
      marital: m.marital,
      occupation: m.occupation,
      nationality: m.nationality,
      validUntil: validUntil ?? m.validUntil,
      bloodType: m.bloodType,
      rawText: m.rawText,
      ocrLineConfidences: m.fieldConfidences,
      extraNeedsVerification: mergedVerify,
      extraNotes: carriedNotes,
    );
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

    final mergedLineConfidences = <String, double>{
      ...fallback.fieldConfidences,
      ...primary.fieldConfidences,
    };

    final Set<String> preservedFlags = {};
    final List<String> conflictNotes = [];

    for (final flag in primary.fieldsNeedingVerification) {
      if (flag == 'name' &&
          primary.name != null &&
          fallback.name != null &&
          primary.name!.trim() == fallback.name!.trim()) {
        continue;
      }
      if (flag == 'rtRw' &&
          _isValidRtRwPart(mergedRt) &&
          _isValidRtRwPart(mergedRw)) {
        continue;
      }
      if (flag == 'address' &&
          primary.address != null &&
          fallback.address != null &&
          primary.address!.trim() == fallback.address!.trim()) {
        continue;
      }
      if (flag == 'nik' ||
          flag == 'name' ||
          flag == 'placeBirth' ||
          flag == 'birthDay' ||
          flag == 'gender' ||
          flag == 'address' ||
          flag == 'province' ||
          flag == 'city') {
        preservedFlags.add(flag);
      }
    }

    // Tandai konflik jika kedua pass memberikan kandidat non-kosong yang berbeda
    if (primary.nik != null &&
        primary.nik!.trim().isNotEmpty &&
        fallback.nik != null &&
        fallback.nik!.trim().isNotEmpty &&
        primary.nik!.trim() != fallback.nik!.trim()) {
      preservedFlags.add('nik');
      conflictNotes.add(
          'Peringatan: Kandidat NIK berbeda antar pass OCR; perlu verifikasi');
    }

    if (primary.name != null &&
        primary.name!.trim().isNotEmpty &&
        fallback.name != null &&
        fallback.name!.trim().isNotEmpty &&
        primary.name!.toUpperCase().trim() !=
            fallback.name!.toUpperCase().trim()) {
      preservedFlags.add('name');
      conflictNotes.add(
          'Peringatan: Kandidat nama berbeda antar pass OCR; perlu verifikasi');
    }

    if (primary.placeBirth != null &&
        primary.placeBirth!.trim().isNotEmpty &&
        fallback.placeBirth != null &&
        fallback.placeBirth!.trim().isNotEmpty &&
        primary.placeBirth!.toUpperCase().trim() !=
            fallback.placeBirth!.toUpperCase().trim()) {
      preservedFlags.add('placeBirth');
      conflictNotes.add(
          'Peringatan: Kandidat tempat lahir berbeda antar pass OCR; perlu verifikasi');
    }

    final String? mergedAddress =
        _pickMoreCompleteAddress(primary.address, fallback.address);
    if (primary.address != null &&
        primary.address!.trim().isNotEmpty &&
        fallback.address != null &&
        fallback.address!.trim().isNotEmpty) {
      final aU =
          primary.address!.toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
      final bU = fallback.address!
          .toUpperCase()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (aU != bU && !aU.startsWith(bU) && !bU.startsWith(aU)) {
        preservedFlags.add('address');
        conflictNotes.add(
            'Peringatan: Kandidat alamat berbeda antar pass OCR; perlu verifikasi');
      }
    }

    if (primary.birthDay != null &&
        primary.birthDay!.trim().isNotEmpty &&
        fallback.birthDay != null &&
        fallback.birthDay!.trim().isNotEmpty &&
        primary.birthDay!.trim() != fallback.birthDay!.trim()) {
      preservedFlags.add('birthDay');
      conflictNotes.add(
          'Peringatan: Kandidat tanggal lahir berbeda antar pass OCR; perlu verifikasi');
    }

    if (primary.gender != null &&
        primary.gender!.trim().isNotEmpty &&
        fallback.gender != null &&
        fallback.gender!.trim().isNotEmpty &&
        primary.gender!.trim() != fallback.gender!.trim()) {
      preservedFlags.add('gender');
      conflictNotes.add(
          'Peringatan: Kandidat jenis kelamin berbeda antar pass OCR; perlu verifikasi');
    }

    String? mergedValidUntil;
    if (primary.validUntil?.toUpperCase().trim() == 'SEUMUR HIDUP' ||
        fallback.validUntil?.toUpperCase().trim() == 'SEUMUR HIDUP') {
      mergedValidUntil = 'SEUMUR HIDUP';
    } else {
      mergedValidUntil = pickNonEmpty(primary.validUntil, fallback.validUntil);
    }

    final carriedNotes = [
      ..._carryPersistentWarnings(primary.validationNotes),
      ...conflictNotes,
    ];

    return _finalizeModel(
      nik: mergedNik,
      name: pickNonEmpty(primary.name, fallback.name),
      birthDay: pickNonEmpty(primary.birthDay, fallback.birthDay),
      placeBirth: pickNonEmpty(primary.placeBirth, fallback.placeBirth),
      gender: pickNonEmpty(primary.gender, fallback.gender),
      address: mergedAddress,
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
      validUntil: mergedValidUntil,
      bloodType: pickNonEmpty(primary.bloodType, fallback.bloodType),
      rawText: pickNonEmpty(primary.rawText, fallback.rawText),
      ocrLineConfidences: mergedLineConfidences,
      extraNeedsVerification: preservedFlags,
      extraNotes: carriedNotes,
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
    Map<String, double> ocrLineConfidences = const {},
    Set<String> repairedFields = const {},
    Set<String> fallbackDerivedFields = const {},
    Set<String> extraNeedsVerification = const {},
    List<String> extraNotes = const [],
  }) {
    final List<String> notes = extraNotes.toSet().toList();
    double score = 0.0;
    double addressMatchScore = 0.0;
    bool provinceMatchedNik = false;
    bool provinceAutoFilledFromNik = false;
    bool provinceMismatchNik = false;
    bool cityMatchedNik = false;
    bool cityAutoFilledFromNik = false;
    bool genderMismatchNik = false;
    bool birthMismatchNik = false;

    if (nik != null && nik.length >= 4) {
      final code2 = nik.substring(0, 2);
      final code4 = nik.substring(0, 4);
      final expectedProv = KtpRegionData.getProvinceByCode(code2);
      final expectedRegency = KtpRegionData.getRegencyByCode(code4);

      if (expectedProv != null) {
        if (province == null || province.isEmpty) {
          province = expectedProv;
          provinceAutoFilledFromNik = true;
          notes.add('Provinsi diisi otomatis dari NIK ($expectedProv)');
          addressMatchScore += 0.15;
        } else {
          final normProv =
              province.toUpperCase().replaceAll('PROVINSI', '').trim();
          if (KtpRegionData.isProvinceMatching(nik, province)) {
            province = expectedProv;
            score += 0.15;
            addressMatchScore += 0.35;
            provinceMatchedNik = true;
          } else if (normProv.similarityTo(expectedProv) >= 0.65) {
            province = expectedProv;
            score += 0.15;
            addressMatchScore += 0.30;
            provinceMatchedNik = true;
          } else {
            provinceMismatchNik = true;
            notes.add(
                'Peringatan: Teks provinsi berbeda dengan kode wilayah NIK');
          }
        }
      }

      if (expectedRegency != null) {
        if (_isInvalidCityValue(city)) {
          city = expectedRegency;
          cityAutoFilledFromNik = true;
          notes
              .add('Kota/Kabupaten diisi otomatis dari NIK ($expectedRegency)');
          addressMatchScore += 0.15;
        } else {
          final upperCity = city!.toUpperCase().trim();
          final regencyCore =
              expectedRegency.replaceAll(RegExp(r'^(KABUPATEN|KOTA)\s+'), '');
          if (upperCity.contains(regencyCore)) {
            score += 0.15;
            addressMatchScore += 0.35;
            cityMatchedNik = true;
          } else if (upperCity.similarityTo(expectedRegency) >= 0.78) {
            city = expectedRegency;
            score += 0.15;
            addressMatchScore += 0.30;
            cityMatchedNik = true;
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
      if (!provinceMatchedNik &&
          KtpRegionData.provinces.values
              .contains(province.toUpperCase().trim())) {
        addressMatchScore += 0.15;
      }
    }
    if (!cityMatchedNik && !_isInvalidCityValue(city)) {
      addressMatchScore += 0.15;
    }

    if (_isReadableTextField(district, minLen: 3)) addressMatchScore += 0.10;
    if (_isReadableTextField(subDistrict, minLen: 3)) addressMatchScore += 0.10;
    if (_isValidRtRwPart(rt)) addressMatchScore += 0.05;
    if (_isValidRtRwPart(rw)) addressMatchScore += 0.05;
    final double addressMatchConfidence =
        double.parse(addressMatchScore.clamp(0.0, 1.0).toStringAsFixed(2));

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
        genderMismatchNik = true;
        notes.add(
            'Peringatan: Jenis kelamin ($gender) tidak sesuai dengan NIK ($expectedGender)');
      }
      if (birthDay != null && birthDay.startsWith(expectedBirthPattern)) {
        score += 0.10;
      } else if (birthDay != null && birthDay.isNotEmpty) {
        birthMismatchNik = true;
        notes.add(
            'Peringatan: Tanggal lahir ($birthDay) tidak sesuai dengan NIK ($expectedBirthPattern)');
      }
    }

    if (name != null && name.length >= 3) score += 0.10;
    if (placeBirth != null && placeBirth.isNotEmpty) score += 0.05;
    if (address != null && address.isNotEmpty) score += 0.05;

    final bool hasCompleteRtRw = _isValidRtRwPart(rt) && _isValidRtRwPart(rw);
    if (!hasCompleteRtRw) {
      notes.add('Peringatan: RT/RW tidak terbaca lengkap');
      score -= 0.05;
    }

    // Per-field confidences and verification flags
    final Map<String, double> fieldConfidences = {};
    final Set<String> needsVerification = {...extraNeedsVerification};

    double baseFieldConf(String key, bool isPresent,
        {double fallbackVal = 0.85}) {
      if (!isPresent) return 0.0;
      return (ocrLineConfidences[key] ?? fallbackVal).clamp(0.0, 1.0);
    }

    // NIK
    double nikConf = (nik != null && nik.isPlausibleNik)
        ? (ocrLineConfidences['nik'] ?? 0.95)
        : ((nik != null && nik.length == 16) ? 0.50 : 0.0);
    if (repairedFields.contains('nik') ||
        fallbackDerivedFields.contains('nik')) {
      nikConf = min(nikConf, 0.65);
      needsVerification.add('nik');
      notes.add(
          'Peringatan: NIK hasil normalisasi/fallback OCR; perlu verifikasi');
    }
    if (extraNeedsVerification.contains('nik')) {
      nikConf = min(nikConf, 0.60);
    }
    fieldConfidences['nik'] =
        double.parse(nikConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (nikConf < 0.70) needsVerification.add('nik');

    // Name
    double nameConf = baseFieldConf(
        'name', _isReadableTextField(name, minLen: 2),
        fallbackVal: 0.90);
    if (fallbackDerivedFields.contains('name')) nameConf *= 0.75;
    if (extraNeedsVerification.contains('name')) nameConf = min(nameConf, 0.60);
    fieldConfidences['name'] =
        double.parse(nameConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (nameConf < 0.70) needsVerification.add('name');

    // Place & BirthDay
    double placeConf = baseFieldConf(
        'placeBirth', _isReadableTextField(placeBirth, minLen: 2),
        fallbackVal: 0.88);
    if (extraNeedsVerification.contains('placeBirth')) {
      placeConf = min(placeConf, 0.60);
    }
    fieldConfidences['placeBirth'] =
        double.parse(placeConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (placeConf < 0.70) needsVerification.add('placeBirth');

    double birthConf = baseFieldConf('birthDay', _isValidBirthDate(birthDay),
        fallbackVal: 0.90);
    if (fallbackDerivedFields.contains('birthDay')) {
      birthConf = min(birthConf, 0.65);
      needsVerification.add('birthDay');
      notes.add(
          'Peringatan: Tanggal lahir diisi dari dekode NIK; perlu verifikasi');
    }
    if (birthMismatchNik) {
      birthConf = min(birthConf, 0.45);
      needsVerification.add('birthDay');
      needsVerification.add('nik');
    }
    if (extraNeedsVerification.contains('birthDay')) {
      birthConf = min(birthConf, 0.60);
    }
    fieldConfidences['birthDay'] =
        double.parse(birthConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (birthConf < 0.70) needsVerification.add('birthDay');

    // Gender
    double genderConf = baseFieldConf(
        'gender', gender == 'LAKI-LAKI' || gender == 'PEREMPUAN',
        fallbackVal: 0.90);
    if (repairedFields.contains('gender')) genderConf = min(genderConf, 0.82);
    if (fallbackDerivedFields.contains('gender')) {
      genderConf = min(genderConf, 0.65);
      needsVerification.add('gender');
    }
    if (genderMismatchNik) {
      genderConf = min(genderConf, 0.45);
      needsVerification.add('gender');
      needsVerification.add('nik');
    }
    if (extraNeedsVerification.contains('gender')) {
      genderConf = min(genderConf, 0.60);
    }
    fieldConfidences['gender'] =
        double.parse(genderConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (genderConf < 0.70) needsVerification.add('gender');

    // Address
    double addrConf = baseFieldConf(
        'address', _isReadableTextField(address, minLen: 3),
        fallbackVal: 0.88);
    if (fallbackDerivedFields.contains('address')) addrConf *= 0.80;
    if (extraNeedsVerification.contains('address')) {
      addrConf = min(addrConf, 0.60);
    }
    fieldConfidences['address'] =
        double.parse(addrConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (addrConf < 0.70) needsVerification.add('address');

    // RT/RW
    double rtRwConf = hasCompleteRtRw
        ? (ocrLineConfidences['rtRw'] ?? 0.90)
        : ((_isValidRtRwPart(rt) || _isValidRtRwPart(rw)) ? 0.45 : 0.0);
    fieldConfidences['rtRw'] =
        double.parse(rtRwConf.clamp(0.0, 1.0).toStringAsFixed(2));
    if (rtRwConf < 0.70) needsVerification.add('rtRw');

    // Region & secondary fields
    fieldConfidences['subDistrict'] = double.parse(baseFieldConf(
            'subDistrict', _isReadableTextField(subDistrict, minLen: 3))
        .toStringAsFixed(2));
    fieldConfidences['district'] = double.parse(
        baseFieldConf('district', _isReadableTextField(district, minLen: 3))
            .toStringAsFixed(2));
    double provConf =
        baseFieldConf('province', _isReadableTextField(province, minLen: 3));
    if (provinceAutoFilledFromNik || provinceMismatchNik) {
      provConf = min(provConf, 0.65);
      needsVerification.add('province');
    }
    fieldConfidences['province'] =
        double.parse(provConf.clamp(0.0, 1.0).toStringAsFixed(2));

    double cityConf = baseFieldConf('city', !_isInvalidCityValue(city));
    if (cityAutoFilledFromNik) {
      cityConf = min(cityConf, 0.65);
      needsVerification.add('city');
    }
    fieldConfidences['city'] =
        double.parse(cityConf.clamp(0.0, 1.0).toStringAsFixed(2));
    fieldConfidences['religion'] = double.parse(
        baseFieldConf('religion', religion != null && religion.isNotEmpty)
            .toStringAsFixed(2));
    fieldConfidences['marital'] = double.parse(
        baseFieldConf('marital', marital != null && marital.isNotEmpty)
            .toStringAsFixed(2));
    fieldConfidences['occupation'] = double.parse(
        baseFieldConf('occupation', occupation != null && occupation.isNotEmpty)
            .toStringAsFixed(2));
    fieldConfidences['nationality'] = double.parse(baseFieldConf(
            'nationality', nationality != null && nationality.isNotEmpty)
        .toStringAsFixed(2));
    fieldConfidences['validUntil'] = double.parse(
        baseFieldConf('validUntil', validUntil != null && validUntil.isNotEmpty)
            .toStringAsFixed(2));

    // Penalize aggregate confidenceScore when core fields need verification or were repaired
    if (repairedFields.contains('nik')) score -= 0.05;
    if (repairedFields.contains('gender')) score -= 0.05;
    if (extraNeedsVerification.contains('name')) score -= 0.05;
    if (extraNeedsVerification.contains('address')) score -= 0.05;
    if (fallbackDerivedFields.contains('birthDay')) score -= 0.05;
    if (fallbackDerivedFields.contains('gender')) score -= 0.05;

    // Separated pipeline, text, and fieldValidation confidences
    int filledPipelineSlots = 0;
    for (final present in [
      nik != null && nik.isPlausibleNik,
      _isReadableTextField(name, minLen: 2),
      _isReadableTextField(placeBirth, minLen: 2),
      birthDay != null && birthDay.isNotEmpty,
      gender == 'LAKI-LAKI' || gender == 'PEREMPUAN',
      _isReadableTextField(address, minLen: 3),
      hasCompleteRtRw,
      _isReadableTextField(subDistrict, minLen: 3),
      _isReadableTextField(district, minLen: 3),
      _isReadableTextField(province, minLen: 3),
      !_isInvalidCityValue(city),
      (religion != null && religion.isNotEmpty) ||
          (marital != null && marital.isNotEmpty) ||
          (occupation != null && occupation.isNotEmpty) ||
          (nationality != null && nationality.isNotEmpty) ||
          (validUntil != null && validUntil.isNotEmpty),
    ]) {
      if (present) filledPipelineSlots++;
    }
    final double pipelineConfidence = double.parse(
        (filledPipelineSlots / 12.0).clamp(0.0, 1.0).toStringAsFixed(2));

    final List<double> lineConfs =
        ocrLineConfidences.values.where((v) => v > 0).toList();
    final double textConfidence = lineConfs.isNotEmpty
        ? double.parse((lineConfs.reduce((a, b) => a + b) / lineConfs.length)
            .clamp(0.0, 1.0)
            .toStringAsFixed(2))
        : pipelineConfidence;

    final List<double> coreFieldVals = [
      fieldConfidences['nik']!,
      fieldConfidences['name']!,
      fieldConfidences['placeBirth']!,
      fieldConfidences['birthDay']!,
      fieldConfidences['gender']!,
      fieldConfidences['address']!,
      fieldConfidences['rtRw']!,
      fieldConfidences['province']!,
      fieldConfidences['city']!,
    ];
    final double fieldValidationConfidence = double.parse(
        (coreFieldVals.reduce((a, b) => a + b) / coreFieldVals.length)
            .clamp(0.0, 1.0)
            .toStringAsFixed(2));

    final double confidenceScore = score.clamp(0.0, 1.0);
    final bool isStructurallyValid = (nik != null && nik.isPlausibleNik) &&
        _isReadableTextField(name, minLen: 2) &&
        _isValidBirthDate(birthDay) &&
        (gender == 'LAKI-LAKI' || gender == 'PEREMPUAN');
    final bool hasAllMandatoryFields = isStructurallyValid &&
        _isReadableTextField(placeBirth, minLen: 2) &&
        _isReadableTextField(address, minLen: 3) &&
        _isReadableTextField(subDistrict, minLen: 3) &&
        _isReadableTextField(district, minLen: 3) &&
        !_isInvalidCityValue(city) &&
        _isReadableTextField(province, minLen: 3);
    final bool hasCriticalVerificationNeeds =
        _criticalDukcapilFields.any(needsVerification.contains);
    final bool hasCrossFieldMismatch =
        genderMismatchNik || birthMismatchNik || provinceMismatchNik;
    final bool isDukcapilReady = hasAllMandatoryFields &&
        !hasCriticalVerificationNeeds &&
        !hasCrossFieldMismatch;

    final List<String> dedupedNotes = notes.toSet().toList();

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
      print(
          'Pipeline Confidence: ${(pipelineConfidence * 100).toStringAsFixed(1)}%');
      print('Text Confidence: ${(textConfidence * 100).toStringAsFixed(1)}%');
      print(
          'Field Validation: ${(fieldValidationConfidence * 100).toStringAsFixed(1)}%');
      print(
          'Address Match: ${(addressMatchConfidence * 100).toStringAsFixed(1)}%');
      print('Needs Verification: ${needsVerification.toList()}');
      print('Structurally Valid: $isStructurallyValid');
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
      pipelineConfidence: pipelineConfidence,
      textConfidence: textConfidence,
      fieldValidationConfidence: fieldValidationConfidence,
      addressMatchConfidence: addressMatchConfidence,
      fieldConfidences: Map.unmodifiable(fieldConfidences),
      fieldsNeedingVerification: List.unmodifiable(needsVerification),
      isStructurallyValid: isStructurallyValid,
      isDukcapilReady: isDukcapilReady,
      validationNotes: dedupedNotes,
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
    final bool hasPlausibleNik = model.nik != null && model.nik!.isPlausibleNik;
    final bool hasAllDetailFields =
        _isReadableTextField(model.name, minLen: 2) &&
            _isReadableTextField(model.placeBirth, minLen: 2) &&
            _isValidBirthDate(model.birthDay) &&
            (model.gender == 'LAKI-LAKI' || model.gender == 'PEREMPUAN') &&
            _isValidRtRwPart(model.rt) &&
            _isValidRtRwPart(model.rw) &&
            !_isInvalidCityValue(model.city) &&
            _isReadableTextField(model.district, minLen: 3) &&
            _isReadableTextField(model.subDistrict, minLen: 3) &&
            _isReadableTextField(model.address, minLen: 3) &&
            _isReadableTextField(model.province, minLen: 3) &&
            model.nationality != null &&
            model.religion != null &&
            model.occupation != null &&
            model.marital != null &&
            model.validUntil != null;
    if (!hasPlausibleNik || !hasAllDetailFields) return false;
    // Allow stopping immediately once every required and detail field is cleanly filled
    // even when confidenceScore is capped (e.g. 0.75) due to verification notes.
    return model.confidenceScore >= 0.70;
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
        _isValidBirthDate(model.birthDay);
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

    // Evaluate photo/OCR readability independently of isDukcapilReady.
    // When all mandatory, structural, address-match, secondary, text (>=0.60),
    // and aggregate confidence (>=minConfidenceScore) checks pass with a full
    // pipelineConfidence (1.0), a minor dip in fieldValidationConfidence caused
    // by multi-pass verification caps should flag isDukcapilReady=false rather
    // than forcing the user to retake an otherwise legible photo.
    final bool hasCompleteStructuredExtraction = unreadable.isEmpty &&
        model.isStructurallyValid &&
        secondaryReadable >= 3 &&
        model.pipelineConfidence >= 1.0 &&
        model.addressMatchConfidence >= 0.80;
    final bool hasLowOcrTextQuality =
        (model.textConfidence > 0 && model.textConfidence < 0.60) ||
            (!hasCompleteStructuredExtraction &&
                model.fieldValidationConfidence > 0 &&
                model.fieldValidationConfidence < 0.65) ||
            (model.pipelineConfidence > 0 && model.pipelineConfidence < 0.80);

    if (secondaryReadable < 3 ||
        hasLowOcrTextQuality ||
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

  /// Evaluates whether a single OCR pass (`0°` vs `180°`) is right-side-up using
  /// NIK plausibility, KTP structure keywords, line vector direction, and
  /// header/footer vertical positions.
  @visibleForTesting
  static ({
    int score,
    bool looksInverted,
    bool isDecisivelyUpright,
    int keywords,
  }) scoreKtpOrientationCandidate(
    RecognizedText recognizedText,
    KtpModel model, {
    double? imageHeight,
  }) {
    int score = 0;
    bool looksInverted = false;
    final int keywords = _countKtpKeywords(recognizedText.text);

    if (model.nik != null && model.nik!.isPlausibleNik) {
      score += 45;
    } else if ((model.nik?.filterNumbersOnly().length ?? 0) == 16) {
      score += 20;
    }
    if (model.isStructurallyValid) score += 25;
    if (model.isDukcapilReady) score += 15;
    score += keywords * 6;

    for (final v in [
      model.name,
      model.birthDay,
      model.placeBirth,
      model.gender,
      model.address,
      model.rt,
      model.rw,
      model.subDistrict,
      model.district,
      model.city,
      model.province,
      model.religion,
      model.marital,
      model.occupation,
      model.nationality,
      model.validUntil,
    ]) {
      if (v != null && v.trim().isNotEmpty) score += 5;
    }

    // Check geometric direction and vertical positions of anchor zones
    double sumCos = 0.0;
    int angleCount = 0;
    double maxBottomY = 0.0;
    final List<({String text, double centerY})> positionedLines = [];

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final r = line.boundingBox;
        maxBottomY = max(maxBottomY, r.bottom);
        final String upper = line.text.toUpperCase();
        positionedLines.add((text: upper, centerY: (r.top + r.bottom) * 0.5));
        if (line.cornerPoints.length >= 2) {
          final p0 = line.cornerPoints[0];
          final p1 = line.cornerPoints[1];
          final double dx = (p1.x - p0.x).toDouble();
          final double dy = (p1.y - p0.y).toDouble();
          final double len = sqrt(dx * dx + dy * dy);
          if (len >= 20.0) {
            sumCos += dx / len;
            angleCount++;
          }
        }
      }
    }

    if (angleCount > 0 && (sumCos / angleCount) < -0.35) {
      score -= 35;
      looksInverted = true;
    }

    bool hasTopHeaderAnchor = false;
    bool hasBottomFooterAnchor = false;
    final double h = (imageHeight != null && imageHeight > 0)
        ? imageHeight
        : max(maxBottomY, 1.0);
    if (h > 1.0) {
      for (final item in positionedLines) {
        final double relY = item.centerY / h;
        final t = item.text;
        if (t.contains('PROVINSI') ||
            t.contains('KABUPATEN') ||
            t.contains('KOTA ')) {
          if (relY <= 0.40) {
            score += 12;
            hasTopHeaderAnchor = true;
          } else if (relY >= 0.62) {
            score -= 28;
            looksInverted = true;
          }
        } else if (t.contains('NIK')) {
          if (relY <= 0.48) {
            score += 8;
          } else if (relY >= 0.58) {
            score -= 18;
            looksInverted = true;
          }
        } else if (t.contains('BERLAKU') ||
            t.contains('SEUMUR') ||
            t.contains('KEWARGA')) {
          if (relY >= 0.48) {
            score += 8;
            hasBottomFooterAnchor = true;
          } else if (relY <= 0.40) {
            score -= 20;
            looksInverted = true;
          }
        }
      }
    }

    final bool hasPlausibleNik = model.nik != null && model.nik!.isPlausibleNik;
    final bool hasStrongVerticalUprightStructure = hasTopHeaderAnchor &&
        (hasBottomFooterAnchor || model.birthDay != null) &&
        keywords >= 4 &&
        (hasPlausibleNik || (model.nik?.filterNumbersOnly().length ?? 0) == 16);

    final bool isDecisivelyUpright = !looksInverted &&
        ((hasPlausibleNik &&
                keywords >= 4 &&
                model.name != null &&
                model.name!.trim().isNotEmpty &&
                model.birthDay != null) ||
            hasStrongVerticalUprightStructure);

    return (
      score: score,
      looksInverted: looksInverted,
      isDecisivelyUpright: isDecisivelyUpright,
      keywords: keywords,
    );
  }

  /// Selects between a `0°` candidate and a `180°` rotated candidate using
  /// visual pasfoto placement + OCR structure/orientation scoring.
  @visibleForTesting
  static String selectBestKtpOrientationCandidate({
    required RecognizedText zeroRecognized,
    required KtpModel zeroModel,
    required RecognizedText flippedRecognized,
    required KtpModel flippedModel,
    double? imageHeight,
  }) {
    final eval0 = scoreKtpOrientationCandidate(
      zeroRecognized,
      zeroModel,
      imageHeight: imageHeight,
    );
    final eval180 = scoreKtpOrientationCandidate(
      flippedRecognized,
      flippedModel,
      imageHeight: imageHeight,
    );
    if (eval180.score > eval0.score) return '180';
    if (eval180.score == eval0.score &&
        eval0.looksInverted &&
        !eval180.looksInverted) {
      return '180';
    }
    return '0';
  }

  /// Runs the full separated pipeline:
  /// `DETECT -> CROP -> ORIENTATION CORRECTION (0/90/180/270) -> OCR -> FIELD EXTRACTION`.
  ///
  /// Exposes [KtpExtractionPipelineResult.cropResult] separately from
  /// [KtpExtractionPipelineResult.ktpModel] so callers and QA can diagnose
  /// crop failures independently from OCR/parsing issues.
  static Future<KtpExtractionPipelineResult> extractKtpWithPipeline(
    File imageFile, {
    KtpValidationOptions options = const KtpValidationOptions(),
    bool collectDebugImages = false,
  }) async {
    final Stopwatch totalSw = Stopwatch()..start();
    final KtpCropResult cropResult = await detectAndCropKtp(
      imageFile,
      saveNormalizedDebugFile: collectDebugImages,
    );
    final Stopwatch ocrSw = Stopwatch()..start();
    final ({
      KtpModel model,
      File ocrInputFile,
      int selectedOrientDeg,
      String orientationNote,
    }) extracted = await _extractWithZoomFallbackCore(
      primaryImage: cropResult.effectiveImageForOcr,
      originalImage: imageFile,
      initialOrientationDegrees: cropResult.orientationDegrees,
      options: options,
      keepFinalOrientedFile: true,
    );
    ocrSw.stop();
    totalSw.stop();

    int? ocrW;
    int? ocrH;
    if (collectDebugImages) {
      final decodedOcr =
          await img.decodeImageFile(extracted.ocrInputFile.absolute.path);
      ocrW = decodedOcr?.width;
      ocrH = decodedOcr?.height;
    }

    final KtpReadabilityResult readability =
        validateKtpReadability(extracted.model, options: options);

    return KtpExtractionPipelineResult(
      cropResult: cropResult,
      ktpModel: extracted.model,
      readability: readability,
      selectedOrientationDegrees: extracted.selectedOrientDeg,
      ocrInputFile: extracted.ocrInputFile,
      ocrInputWidth: ocrW,
      ocrInputHeight: ocrH,
      ocrDurationMs: ocrSw.elapsedMilliseconds,
      totalDurationMs: totalSw.elapsedMilliseconds,
      orientationDecisionNote: extracted.orientationNote,
    );
  }

  /// Runs multi-pass KTP OCR extraction, automatically normalizing upright
  /// orientation (`0°/90°/180°/270°`) before running zoomed card region crops
  /// (`text_col`, `upper`, `lower`, `gray_enh`) and original-image fallback.
  static Future<KtpModel> extractKtpWithZoomFallback({
    required File primaryImage,
    File? secondaryImage,
    required File originalImage,
    KtpValidationOptions options = const KtpValidationOptions(),
  }) async {
    final result = await _extractWithZoomFallbackCore(
      primaryImage: primaryImage,
      secondaryImage: secondaryImage,
      originalImage: originalImage,
      options: options,
      keepFinalOrientedFile: false,
    );
    return result.model;
  }

  static Future<
      ({
        KtpModel model,
        File ocrInputFile,
        int selectedOrientDeg,
        String orientationNote,
      })> _extractWithZoomFallbackCore({
    required File primaryImage,
    File? secondaryImage,
    required File originalImage,
    int initialOrientationDegrees = 0,
    KtpValidationOptions options = const KtpValidationOptions(),
    bool keepFinalOrientedFile = false,
  }) async {
    final List<KtpModel> candidates = [];
    final List<({File file, int rank, int keywords, bool hasNik})> passRecords =
        [];
    final Set<String> seenPaths = {};
    final List<File> tempFiles = [];

    Future<({RecognizedText rt, KtpModel model})> evaluatePassOnly(
        File file) async {
      final rt = await recognizeFile(file);
      final model = extractFromOcr(rt);
      return (rt: rt, model: model);
    }

    void recordCandidate(File file, KtpModel model) {
      if (seenPaths.add(file.path)) {
        candidates.add(model);
        passRecords.add((
          file: file,
          rank: _modelQualityRank(model),
          keywords: _countKtpKeywords(model.rawText ?? ''),
          hasNik: model.nik != null && model.nik!.isPlausibleNik,
        ));
      }
    }

    Future<KtpModel> addPass(File file) async {
      if (!seenPaths.add(file.path)) return candidates.last;
      final model = await extractKtp(file);
      candidates.add(model);
      passRecords.add((
        file: file,
        rank: _modelQualityRank(model),
        keywords: _countKtpKeywords(model.rawText ?? ''),
        hasNik: model.nik != null && model.nik!.isPlausibleNik,
      ));
      return model;
    }

    File activePrimary = primaryImage;
    int selectedOrientDeg = initialOrientationDegrees;
    final List<String> orientNotes = [];

    try {
      // Stage 3: Orientation Correction (handle portrait 90/270 fallback & 0/180 upright check)
      img.Image? primaryDecoded;
      try {
        final bytes = await primaryImage.readAsBytes();
        final decoded = img.decodeImage(bytes);
        if (decoded != null) {
          primaryDecoded = img.bakeOrientation(decoded);
        }
      } catch (_) {}

      if (primaryDecoded != null &&
          primaryDecoded.width < primaryDecoded.height * 0.90) {
        // Fallback portrait photo (crop did not trigger): inspect OCR text direction to rotate 90°/270°
        final firstPass = await evaluatePassOnly(primaryImage);
        final double tilt = _estimateKtpTiltDegrees(firstPass.rt);
        final int snapDeg = tilt >= 45.0
            ? 270
            : (tilt <= -45.0 ? 90 : (tilt.abs() >= 135.0 ? 180 : 270));
        orientNotes.add(
            'portrait fallback tilt=${tilt.toStringAsFixed(1)}° -> rot $snapDeg°');
        final File? rotFile =
            await DocumentCropper.createRotatedCopy(primaryImage, snapDeg);
        if (rotFile != null) {
          tempFiles.add(rotFile);
          activePrimary = rotFile;
          selectedOrientDeg = (selectedOrientDeg + snapDeg) % 360;
          try {
            final b = await rotFile.readAsBytes();
            final d = img.decodeImage(b);
            if (d != null) primaryDecoded = d;
          } catch (_) {}
        } else {
          // Only record portrait raw pass if rotation failed
          recordCandidate(primaryImage, firstPass.model);
        }
      }

      double imgHeight = primaryDecoded?.height.toDouble() ?? 0.0;
      String pasfotoSide = 'unknown';
      if (primaryDecoded != null &&
          primaryDecoded.width >= primaryDecoded.height * 0.90) {
        pasfotoSide =
            KtpVisualDetector.analyzeUprightVsInvertedVisual(primaryDecoded)
                .pasfotoSide;
      }
      orientNotes.add('pasfoto=$pasfotoSide');

      // Arbitrate 0° vs 180° in isolation and record ONLY the winning upright candidate
      // so inverted OCR noise never pollutes pickBestAndMerge.
      final File candidateZero = activePrimary;
      if (pasfotoSide == 'left') {
        final File? flippedFirst =
            await DocumentCropper.createRotatedCopy(candidateZero, 180);
        if (flippedFirst != null) {
          tempFiles.add(flippedFirst);
          final pass180 = await evaluatePassOnly(flippedFirst);
          final eval180 = scoreKtpOrientationCandidate(
            pass180.rt,
            pass180.model,
            imageHeight: imgHeight,
          );
          if (eval180.isDecisivelyUpright) {
            activePrimary = flippedFirst;
            selectedOrientDeg = (selectedOrientDeg + 180) % 360;
            recordCandidate(flippedFirst, pass180.model);
            orientNotes.add('flipped 180° (decisive score=${eval180.score})');
          } else {
            final pass0 = await evaluatePassOnly(candidateZero);
            final choice = selectBestKtpOrientationCandidate(
              zeroRecognized: pass0.rt,
              zeroModel: pass0.model,
              flippedRecognized: pass180.rt,
              flippedModel: pass180.model,
              imageHeight: imgHeight,
            );
            orientNotes.add('dual 0/180 -> chose $choice°');
            if (choice == '180') {
              activePrimary = flippedFirst;
              selectedOrientDeg = (selectedOrientDeg + 180) % 360;
              recordCandidate(flippedFirst, pass180.model);
            } else {
              recordCandidate(candidateZero, pass0.model);
            }
          }
        }
      }

      if (!seenPaths.contains(activePrimary.path)) {
        final pass0 = await evaluatePassOnly(activePrimary);
        final eval0 = scoreKtpOrientationCandidate(
          pass0.rt,
          pass0.model,
          imageHeight: imgHeight,
        );
        final bool skipDualForConfidentRight = pasfotoSide == 'right' &&
            !eval0.looksInverted &&
            eval0.keywords >= 4 &&
            ((pass0.model.nik != null && pass0.model.nik!.isPlausibleNik) ||
                pass0.model.birthDay != null);

        if (eval0.isDecisivelyUpright || skipDualForConfidentRight) {
          recordCandidate(activePrimary, pass0.model);
          orientNotes.add('kept 0° (score=${eval0.score}, fastUpright=true)');
        } else {
          final File? flipped =
              await DocumentCropper.createRotatedCopy(activePrimary, 180);
          if (flipped != null) {
            tempFiles.add(flipped);
            final pass180 = await evaluatePassOnly(flipped);
            final choice = selectBestKtpOrientationCandidate(
              zeroRecognized: pass0.rt,
              zeroModel: pass0.model,
              flippedRecognized: pass180.rt,
              flippedModel: pass180.model,
              imageHeight: imgHeight,
            );
            orientNotes.add('dual 0/180 -> chose $choice°');
            if (choice == '180') {
              activePrimary = flipped;
              selectedOrientDeg = (selectedOrientDeg + 180) % 360;
              recordCandidate(flipped, pass180.model);
            } else {
              recordCandidate(activePrimary, pass0.model);
            }
          } else {
            recordCandidate(activePrimary, pass0.model);
          }
        }
      }

      var merged = pickBestAndMerge(candidates);
      if (_isDetailedKtpComplete(merged, options: options)) {
        if (keepFinalOrientedFile) {
          tempFiles.removeWhere((f) => f.path == activePrimary.path);
        }
        return (
          model: merged,
          ocrInputFile: activePrimary,
          selectedOrientDeg: selectedOrientDeg,
          orientationNote: orientNotes.join('; '),
        );
      }

      // Skip lower-res/uncropped originalImage when rectified activePrimary already
      // captured a plausible NIK + core identity structure, saving a redundant pass.
      final bool primaryHasStrongStructure =
          activePrimary.path != originalImage.path &&
              merged.nik != null &&
              merged.nik!.isPlausibleNik &&
              merged.isStructurallyValid &&
              _countKtpKeywords(merged.rawText ?? '') >= 5;

      if (!primaryHasStrongStructure &&
          !seenPaths.contains(originalImage.path)) {
        File origFallbackFile = originalImage;
        if (activePrimary.path != originalImage.path &&
            selectedOrientDeg != 0) {
          img.Image? origDecoded;
          try {
            final b = await originalImage.readAsBytes();
            final d = img.decodeImage(b);
            if (d != null) origDecoded = img.bakeOrientation(d);
          } catch (_) {}
          if (origDecoded != null &&
              origDecoded.width < origDecoded.height * 0.90) {
            final rotatedOrig = await DocumentCropper.createRotatedCopy(
                originalImage, selectedOrientDeg);
            if (rotatedOrig != null) {
              tempFiles.add(rotatedOrig);
              origFallbackFile = rotatedOrig;
            }
          }
        }
        await addPass(origFallbackFile);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          if (keepFinalOrientedFile) {
            tempFiles.removeWhere((f) => f.path == activePrimary.path);
          }
          return (
            model: merged,
            ocrInputFile: activePrimary,
            selectedOrientDeg: selectedOrientDeg,
            orientationNote: orientNotes.join('; '),
          );
        }
      }

      if (secondaryImage != null && !seenPaths.contains(secondaryImage.path)) {
        await addPass(secondaryImage);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          if (keepFinalOrientedFile) {
            tempFiles.removeWhere((f) => f.path == activePrimary.path);
          }
          return (
            model: merged,
            ocrInputFile: activePrimary,
            selectedOrientDeg: selectedOrientDeg,
            orientationNote: orientNotes.join('; '),
          );
        }
      }

      // Select highest-retention zoom source (preferring upright activePrimary on ties):
      // never slice a clipped crop when another candidate captured more card text/NIK.
      final sortedRecords = List.of(passRecords)
        ..sort((a, b) {
          if (a.hasNik != b.hasNik) return a.hasNik ? -1 : 1;
          final rankCmp = b.rank.compareTo(a.rank);
          if (rankCmp != 0) return rankCmp;
          final kwCmp = b.keywords.compareTo(a.keywords);
          if (kwCmp != 0) return kwCmp;
          if (a.file.path == activePrimary.path) return -1;
          if (b.file.path == activePrimary.path) return 1;
          return 0;
        });
      File zoomSource = sortedRecords.first.file;

      // Targeted zoom bands: only run the band(s) needed for missing/weak fields
      final bool missingUpper = merged.nik == null ||
          !merged.nik!.isPlausibleNik ||
          !_isReadableTextField(merged.name, minLen: 2) ||
          !_isReadableTextField(merged.placeBirth, minLen: 2) ||
          !_isValidBirthDate(merged.birthDay) ||
          (merged.gender != 'LAKI-LAKI' && merged.gender != 'PEREMPUAN') ||
          !_isReadableTextField(merged.province, minLen: 3) ||
          _isInvalidCityValue(merged.city);

      final bool missingLower =
          !_isReadableTextField(merged.address, minLen: 3) ||
              !_isValidRtRwPart(merged.rt) ||
              !_isValidRtRwPart(merged.rw) ||
              !_isReadableTextField(merged.subDistrict, minLen: 3) ||
              !_isReadableTextField(merged.district, minLen: 3) ||
              merged.religion == null ||
              merged.marital == null ||
              merged.occupation == null ||
              merged.nationality == null ||
              merged.validUntil == null;

      final List<String> targetTags = [];
      if (missingUpper && missingLower) {
        targetTags.addAll(['text_col', 'upper', 'lower']);
      } else if (missingUpper) {
        targetTags.add('upper');
      } else if (missingLower) {
        targetTags.add('lower');
      } else {
        targetTags.add('text_col');
      }

      List<File> zoomedBands = await DocumentCropper.createZoomedKtpBands(
        zoomSource,
        onlyTags: targetTags,
      );
      if (zoomedBands.isEmpty) {
        for (final rec in sortedRecords.skip(1)) {
          zoomedBands = await DocumentCropper.createZoomedKtpBands(
            rec.file,
            onlyTags: targetTags,
          );
          if (zoomedBands.isNotEmpty) {
            zoomSource = rec.file;
            break;
          }
        }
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
            onlyTags: targetTags,
          );
        }
      }

      tempFiles.addAll(zoomedBands);

      for (final bandFile in zoomedBands) {
        await addPass(bandFile);
        merged = pickBestAndMerge(candidates);
        if (_isDetailedKtpComplete(merged, options: options)) {
          if (keepFinalOrientedFile) {
            tempFiles.removeWhere((f) => f.path == activePrimary.path);
          }
          return (
            model: merged,
            ocrInputFile: activePrimary,
            selectedOrientDeg: selectedOrientDeg,
            orientationNote: orientNotes.join('; '),
          );
        }
      }

      // Run high-contrast grayscale rescue ONLY when critical fields remain missing or low text confidence
      final bool stillMissingCritical = merged.nik == null ||
          !merged.nik!.isPlausibleNik ||
          !merged.isStructurallyValid ||
          !_isReadableTextField(merged.address, minLen: 3) ||
          !_isValidRtRwPart(merged.rt) ||
          !_isValidRtRwPart(merged.rw) ||
          (merged.textConfidence > 0 && merged.textConfidence < 0.62);

      if (stillMissingCritical) {
        final grayBands = await DocumentCropper.createZoomedKtpBands(
          zoomSource,
          onlyTags: const ['gray_enh'],
        );
        tempFiles.addAll(grayBands);
        for (final grayFile in grayBands) {
          await addPass(grayFile);
          merged = pickBestAndMerge(candidates);
        }
        if (grayBands.isEmpty) {
          final File? enhancedCopy =
              await DocumentCropper.createEnhancedOcrCopy(zoomSource);
          if (enhancedCopy != null) {
            tempFiles.add(enhancedCopy);
            await addPass(enhancedCopy);
            merged = pickBestAndMerge(candidates);
          }
        }
      }

      if (keepFinalOrientedFile) {
        tempFiles.removeWhere((f) => f.path == activePrimary.path);
      }
      return (
        model: merged,
        ocrInputFile: activePrimary,
        selectedOrientDeg: selectedOrientDeg,
        orientationNote: orientNotes.join('; '),
      );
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
