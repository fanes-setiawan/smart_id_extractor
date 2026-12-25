import 'dart:io';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/utils/ocr.dart';

import 'ktp_blur_detector_prototype.dart';

/// Isolated KTP Document Crop Quality Scoring prototype (outside `lib/`).
///
/// Evaluates only KTP Document Crop outputs (never touches Face Photo Crop).
/// Every sub-score maps to a directly measurable signal with documented limits.
enum CropQualityStatus { excellent, acceptable, poor }

class CropQualityScore {
  final int totalScore; // 0..100 (scaled to measured metrics only)
  final CropQualityStatus status;
  final bool needsFallback;
  final List<String> reasons;
  final Map<String, dynamic> metrics;

  const CropQualityScore({
    required this.totalScore,
    required this.status,
    required this.needsFallback,
    required this.reasons,
    required this.metrics,
  });

  Map<String, dynamic> toJson() => {
        'total_score': totalScore,
        'status': status.name,
        'needs_fallback': needsFallback,
        'reasons': reasons,
        'metrics': metrics,
      };
}

class KtpCropQualityScorer {
  KtpCropQualityScorer._();

  static const double _id1AspectRatio = 1.5858;

  /// Scores a cropped KTP document image against the original input OCR.
  ///
  /// When [fourCornerRetentionScore] is `null` (no corner ground truth), that
  /// metric is marked `unvalidated` and the remaining measured weights are
  /// normalized to 0..100 rather than inventing a score.
  static Future<CropQualityScore> score({
    required File? croppedFile,
    required File originalFile,
    RecognizedText? precomputedOriginalOcr,
    double? fourCornerRetentionScore,
    double? perspectiveSkewDeg,
  }) async {
    if (croppedFile == null || !await croppedFile.exists()) {
      return const CropQualityScore(
        totalScore: 0,
        status: CropQualityStatus.poor,
        needsFallback: true,
        reasons: ['Crop output missing (null or file does not exist).'],
        metrics: {'cropped_exists': false},
      );
    }

    final decoded = await img.decodeImageFile(croppedFile.absolute.path);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return const CropQualityScore(
        totalScore: 0,
        status: CropQualityStatus.poor,
        needsFallback: true,
        reasons: ['Failed to decode cropped image.'],
        metrics: {'cropped_exists': true, 'decoded': false},
      );
    }

    final List<String> reasons = [];
    double earned = 0.0;
    double maxPossible = 0.0;

    // 1. Aspect ratio consistency (weight: 25)
    const double wAspect = 25.0;
    maxPossible += wAspect;
    final double aspect = decoded.width / decoded.height;
    final double aspectError =
        (aspect - _id1AspectRatio).abs() / _id1AspectRatio;
    final double aspectRatioPts = (1.0 - (aspectError / 0.25)).clamp(0.0, 1.0);
    earned += wAspect * aspectRatioPts;
    if (aspectError > 0.15) {
      reasons.add(
        'Aspect ratio ${aspect.toStringAsFixed(3)} deviates >15% from ID-1 ($_id1AspectRatio).',
      );
    }

    // 2. Cropped image resolution (weight: 20)
    const double wRes = 20.0;
    maxPossible += wRes;
    final double resPts;
    if (decoded.width >= 960 && decoded.height >= 600) {
      resPts = 1.0;
    } else if (decoded.width >= 640 && decoded.height >= 400) {
      resPts = 0.65;
      reasons.add(
          'Resolution ${decoded.width}x${decoded.height} is below optimal (960x600).');
    } else {
      resPts = 0.25;
      reasons.add(
          'Resolution ${decoded.width}x${decoded.height} is too low for reliable OCR.');
    }
    earned += wRes * resPts;

    // 3. Image sharpness (weight: 20, provisional VoL thresholds)
    const double wSharp = 20.0;
    maxPossible += wSharp;
    final blur = await KtpBlurDetectorPrototype.evaluateFile(croppedFile);
    final double? lapVar = blur?.laplacianVariance;
    double sharpPts = 0.5;
    if (blur != null) {
      if (blur.category == BlurCategory.sharp) {
        sharpPts = 1.0;
      } else if (blur.category == BlurCategory.slightlyBlurry) {
        sharpPts = 0.6;
        reasons.add(
            'Image sharpness is slightly blurry (VoL=${lapVar!.toStringAsFixed(1)}, provisional).');
      } else {
        sharpPts = 0.1;
        reasons.add(
            'Image is blurry (VoL=${lapVar!.toStringAsFixed(1)}, provisional).');
      }
    }
    earned += wSharp * sharpPts;

    // 4. OCR text retention (weight: 25)
    const double wRetention = 25.0;
    maxPossible += wRetention;
    final RecognizedText origOcr =
        precomputedOriginalOcr ?? await recognizeFile(originalFile);
    final RecognizedText cropOcr = await recognizeFile(croppedFile);
    final double retention = _tokenRetention(origOcr.text, cropOcr.text);
    earned += wRetention * retention.clamp(0.0, 1.0);
    if (retention < 0.85) {
      reasons.add(
        'OCR text retention ${(retention * 100).toStringAsFixed(1)}% is below 85% (possible clipping).',
      );
    }

    // 5. Card boundary completeness (weight: 10, only if ground truth provided)
    if (fourCornerRetentionScore != null) {
      const double wBound = 10.0;
      maxPossible += wBound;
      final clamped = fourCornerRetentionScore.clamp(0.0, 1.0);
      earned += wBound * clamped;
      if (clamped < 0.85) {
        reasons.add('Card boundary completeness below 85%.');
      }
    } else {
      reasons.add(
          'Corner boundary completeness: unvalidated (no ground truth corners).');
    }

    final int score =
        maxPossible > 0 ? ((earned / maxPossible) * 100).round() : 0;
    final CropQualityStatus status = score >= 80
        ? CropQualityStatus.excellent
        : (score >= 60 ? CropQualityStatus.acceptable : CropQualityStatus.poor);
    final bool needsFallback = status == CropQualityStatus.poor ||
        retention < 0.70 ||
        aspectError > 0.20;

    return CropQualityScore(
      totalScore: score,
      status: status,
      needsFallback: needsFallback,
      reasons: reasons,
      metrics: {
        'resolution': '${decoded.width}x${decoded.height}',
        'aspect_ratio': double.parse(aspect.toStringAsFixed(3)),
        'laplacian_variance':
            lapVar == null ? null : double.parse(lapVar.toStringAsFixed(2)),
        'blur_category': blur?.category.name,
        'text_retention': double.parse(retention.toStringAsFixed(3)),
        'perspective_skew_deg': perspectiveSkewDeg,
        'boundary_completeness': fourCornerRetentionScore,
      },
    );
  }

  static double _tokenRetention(String original, String cropped) {
    final origTokens = original
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();
    if (origTokens.isEmpty) return 1.0;
    final cropTokens = cropped
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();
    return origTokens.intersection(cropTokens).length / origTokens.length;
  }
}
