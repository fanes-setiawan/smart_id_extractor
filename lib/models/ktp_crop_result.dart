import 'dart:io';

import '../utils/utils.dart';
import 'ktp_model.dart';
import 'ktp_validation.dart';

/// Independent Status 1: Physical document/card detection outcome.
enum KtpDocumentDetectionStatus {
  /// Physical 4-corner card bounds detected and rectified/rotated.
  detected,

  /// Input was already a tight ID-1 card crop; original preserved losslessly.
  alreadyCropped,

  /// Card boundaries could not be isolated confidently; fell back to original.
  fallbackOriginal,
}

/// Independent Status 2: OCR text & identity field extraction outcome.
///
/// A crop fallback (`fallbackOriginal`) does NOT imply OCR extraction failed.
enum KtpOcrExtractionStatus {
  /// Core identity structure (`nik`, `name`, `birthDay`, `gender`) extracted.
  extracted,

  /// Some KTP fields or text read, but core identity structure is incomplete.
  partial,

  /// No usable KTP fields extracted.
  failed,
}

/// Independent Status 3: Downstream readiness / verification status.
enum KtpDataValidationStatus {
  /// Structurally valid, mandatory fields complete, readable, and no critical
  /// field verification blockers (`isDukcapilReady && readability.isValid`).
  readyForDukcapil,

  /// Data extracted and readable, but requires user confirmation on flagged fields
  /// or optional details before submission.
  needsVerification,

  /// Input unreadable or core KTP fields incomplete/failed validation.
  unreadableOrIncomplete,
}

/// Standalone output of the OCR-free KTP detection & perspective crop stage.
///
/// Allows callers and QA tools to inspect whether the KTP card itself was
/// located, straightened, and cropped properly *before* OCR is executed.
class KtpCropResult {
  /// True when a physical KTP card was confidently detected & cropped
  /// (or the input image was already a tightly-cropped ID-1 KTP).
  final bool detected;

  /// Rectified/cropped card file produced by preprocessing (`null` when using
  /// the untouched original input or when detection fell back).
  final File? croppedFile;

  /// Always preserves the original uncropped input image as fallback.
  final File inputFile;

  /// Image file that downstream orientation & OCR stages should read next.
  File get effectiveImageForOcr => croppedFile ?? inputFile;

  /// Applied geometric rotation in degrees (`0`, `90`, `180`, `270`) or rounded angle.
  final int orientationDegrees;

  /// True when the input was already a clean landscape ID-1 card and resaving was skipped.
  final bool isAlreadyTightlyCropped;

  /// Estimated confidence of card boundary detection (`0.0 .. 1.0`).
  final double confidence;

  /// Detection method used (`visual_quad`, `already_cropped_id1`, `rotated_id1`,
  /// `tflite_object`, or `fallback_original`).
  final String method;

  /// Detected 4 corner coordinates in upright source-image pixels, if available.
  final CardCorners? corners;

  /// Human-readable status or fallback reason.
  final String? statusMessage;

  /// EXIF/orientation-normalized source image saved when inspector debug mode
  /// is enabled (`saveNormalizedDebugFile: true`).
  final File? normalizedFile;

  /// Pixel width & height of the EXIF-normalized source image, if captured.
  final int? sourceWidth;
  final int? sourceHeight;

  /// Pixel width & height of [croppedFile], if a new cropped image was created.
  final int? croppedWidth;
  final int? croppedHeight;

  /// Elapsed time in milliseconds for OCR-free detection & perspective crop.
  final int cropDurationMs;

  /// Explicit fallback/skip reason when `croppedFile == null` or fallback occurred.
  final String? fallbackReason;

  const KtpCropResult({
    required this.detected,
    required this.croppedFile,
    required this.inputFile,
    this.orientationDegrees = 0,
    this.isAlreadyTightlyCropped = false,
    this.confidence = 0.0,
    required this.method,
    this.corners,
    this.statusMessage,
    this.normalizedFile,
    this.sourceWidth,
    this.sourceHeight,
    this.croppedWidth,
    this.croppedHeight,
    this.cropDurationMs = 0,
    this.fallbackReason,
  });

  /// Explicit document detection status independent of OCR extraction outcome.
  KtpDocumentDetectionStatus get detectionStatus {
    if (isAlreadyTightlyCropped) {
      return KtpDocumentDetectionStatus.alreadyCropped;
    }
    return detected
        ? KtpDocumentDetectionStatus.detected
        : KtpDocumentDetectionStatus.fallbackOriginal;
  }
}

/// Combined result separating preprocessing (`cropResult`) from OCR/field
/// extraction (`ktpModel`) and image-readability validation (`readability`).
class KtpExtractionPipelineResult {
  final KtpCropResult cropResult;
  final KtpModel ktpModel;
  final KtpReadabilityResult readability;

  /// Upright orientation angle selected (`0` or `180` after ID-1 rectification,
  /// or `0`/`90`/`180`/`270` relative to original upright input).
  final int selectedOrientationDegrees;

  /// Final upright KTP image file processed by main OCR.
  final File ocrInputFile;

  /// Pixel width & height of [ocrInputFile], when collected.
  final int? ocrInputWidth;
  final int? ocrInputHeight;

  /// Elapsed time in milliseconds for Orientation Correction + OCR stage.
  final int ocrDurationMs;

  /// Total end-to-end duration in milliseconds (`crop` + `ocr`).
  final int totalDurationMs;

  /// Diagnostic note describing orientation selection (`0°` vs `180°`, `90°`/`270°`).
  final String? orientationDecisionNote;

  const KtpExtractionPipelineResult({
    required this.cropResult,
    required this.ktpModel,
    required this.readability,
    required this.selectedOrientationDegrees,
    required this.ocrInputFile,
    this.ocrInputWidth,
    this.ocrInputHeight,
    this.ocrDurationMs = 0,
    this.totalDurationMs = 0,
    this.orientationDecisionNote,
  });

  /// 1. Physical document detection status (crop stage).
  KtpDocumentDetectionStatus get documentDetectionStatus =>
      cropResult.detectionStatus;

  /// 2. OCR field extraction status (independent of whether crop fell back).
  KtpOcrExtractionStatus get documentExtractionStatus {
    if (ktpModel.isStructurallyValid) {
      return KtpOcrExtractionStatus.extracted;
    }
    final bool hasAnyCoreOrAdminField = (ktpModel.nik != null &&
            ktpModel.nik!.trim().isNotEmpty) ||
        (ktpModel.name != null && ktpModel.name!.trim().isNotEmpty) ||
        (ktpModel.birthDay != null && ktpModel.birthDay!.trim().isNotEmpty) ||
        (ktpModel.address != null && ktpModel.address!.trim().isNotEmpty) ||
        (ktpModel.province != null && ktpModel.province!.trim().isNotEmpty);
    return hasAnyCoreOrAdminField
        ? KtpOcrExtractionStatus.partial
        : KtpOcrExtractionStatus.failed;
  }

  /// True whenever OCR extracted usable KTP data (`extracted` or `partial`).
  bool get hasExtractedData =>
      documentExtractionStatus != KtpOcrExtractionStatus.failed;

  /// 3. Data validation & Dukcapil readiness status.
  KtpDataValidationStatus get dataValidationStatus {
    if (ktpModel.isDukcapilReady && readability.isValid) {
      return KtpDataValidationStatus.readyForDukcapil;
    }
    if (ktpModel.isStructurallyValid && readability.isValid) {
      return KtpDataValidationStatus.needsVerification;
    }
    return KtpDataValidationStatus.unreadableOrIncomplete;
  }
}
