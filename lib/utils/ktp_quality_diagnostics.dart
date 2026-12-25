import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../models/ktp_crop_result.dart';
import '../models/ktp_model.dart';
import '../models/ktp_validation.dart';

/// Lightweight diagnostic metrics for captured/cropped KTP frames prior to OCR.
class KtpImageQualityMetrics {
  /// Mean absolute 4-neighbor Laplacian edge energy (`0..255+`) over card ROI.
  final double sharpnessScore;

  /// Fraction (`0.0..1.0`) of near-saturated specular/glare pixels in card ROI.
  final double glareScore;

  /// Mean luminance (`0.0..255.0`) over card ROI.
  final double brightnessScore;

  const KtpImageQualityMetrics({
    required this.sharpnessScore,
    required this.glareScore,
    required this.brightnessScore,
  });
}

/// Diagnostic-only frame quality & readability logger.
///
/// Computes image sharpness, glare, and brightness strictly for telemetry without
/// altering OCR behavior, model fields, or existing readability thresholds.
class KtpQualityDiagnostics {
  static Future<KtpImageQualityMetrics> inspectFile(File imageFile) async {
    try {
      final bytes = await imageFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return const KtpImageQualityMetrics(
          sharpnessScore: 0.0,
          glareScore: 0.0,
          brightnessScore: 0.0,
        );
      }
      return inspectImage(decoded);
    } catch (_) {
      return const KtpImageQualityMetrics(
        sharpnessScore: 0.0,
        glareScore: 0.0,
        brightnessScore: 0.0,
      );
    }
  }

  static KtpImageQualityMetrics inspectImage(img.Image source) {
    final oriented = img.bakeOrientation(source);
    final int maxDim = max(oriented.width, oriented.height);
    final img.Image sample = maxDim > 180
        ? img.copyResize(
            oriented,
            width: oriented.width >= oriented.height ? 180 : null,
            height: oriented.height > oriented.width ? 180 : null,
            interpolation: img.Interpolation.nearest,
          )
        : oriented;

    final int w = sample.width;
    final int h = sample.height;
    if (w < 4 || h < 4) {
      return const KtpImageQualityMetrics(
        sharpnessScore: 0.0,
        glareScore: 0.0,
        brightnessScore: 0.0,
      );
    }

    // Focus telemetry inside inner 75% card ROI so outer desk borders don't skew metrics.
    final int x0 = (w * 0.125).round().clamp(1, w - 3);
    final int x1 = (w * 0.875).round().clamp(x0 + 2, w - 1);
    final int y0 = (h * 0.125).round().clamp(1, h - 3);
    final int y1 = (h * 0.875).round().clamp(y0 + 2, h - 1);

    final List<double> lum = List<double>.filled(w * h, 0.0);
    int glarePixels = 0;
    double lumaSum = 0.0;
    int roiCount = 0;

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = sample.getPixel(x, y);
        final double r = p.r.toDouble();
        final double g = p.g.toDouble();
        final double b = p.b.toDouble();
        final double yVal = 0.299 * r + 0.587 * g + 0.114 * b;
        lum[y * w + x] = yVal;

        if (x >= x0 && x < x1 && y >= y0 && y < y1) {
          roiCount++;
          lumaSum += yVal;
          if (yVal >= 242.0 && min(r, min(g, b)) >= 232.0) {
            glarePixels++;
          }
        }
      }
    }

    if (roiCount == 0) {
      return const KtpImageQualityMetrics(
        sharpnessScore: 0.0,
        glareScore: 0.0,
        brightnessScore: 0.0,
      );
    }

    double lapSum = 0.0;
    for (int y = y0; y < y1; y++) {
      for (int x = x0; x < x1; x++) {
        final int idx = y * w + x;
        final double lap = (4.0 * lum[idx] -
                lum[idx - 1] -
                lum[idx + 1] -
                lum[idx - w] -
                lum[idx + w])
            .abs();
        lapSum += lap;
      }
    }

    return KtpImageQualityMetrics(
      sharpnessScore: double.parse((lapSum / roiCount).toStringAsFixed(2)),
      glareScore: double.parse((glarePixels / roiCount).toStringAsFixed(4)),
      brightnessScore: double.parse((lumaSum / roiCount).toStringAsFixed(2)),
    );
  }

  /// Explains the exact indicator(s) responsible when `validateKtpReadability` rejects.
  static String describeRejectionReason({
    required KtpModel model,
    required KtpReadabilityResult readability,
    KtpValidationOptions options = const KtpValidationOptions(),
  }) {
    if (readability.isValid) return 'none';
    if (readability.unreadableFields.isNotEmpty) {
      return 'unreadable_fields(${readability.unreadableFields.join(",")})';
    }
    if (options.expectedNik != null &&
        readability.errorMessage != null &&
        readability.errorMessage!.contains('tidak sesuai dengan NIK')) {
      return 'nik_mismatch';
    }
    if (options.expectedName != null &&
        readability.errorMessage != null &&
        readability.errorMessage!.contains('tidak sesuai dengan nama')) {
      return 'name_mismatch';
    }

    final List<String> reasons = [];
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
    if (secondaryReadable < 3) {
      reasons.add('secondaryReadable=$secondaryReadable<3');
    }
    if (model.textConfidence > 0 && model.textConfidence < 0.60) {
      reasons.add(
          'textConfidence=${model.textConfidence.toStringAsFixed(2)}<0.60');
    }
    if (model.fieldValidationConfidence > 0 &&
        model.fieldValidationConfidence < 0.65) {
      reasons.add(
          'fieldValidationConfidence=${model.fieldValidationConfidence.toStringAsFixed(2)}<0.65');
    }
    if (model.pipelineConfidence > 0 && model.pipelineConfidence < 0.80) {
      reasons.add(
          'pipelineConfidence=${model.pipelineConfidence.toStringAsFixed(2)}<0.80');
    }
    if (model.confidenceScore < options.minConfidenceScore) {
      reasons.add(
          'confidenceScore=${model.confidenceScore.toStringAsFixed(2)}<${options.minConfidenceScore.toStringAsFixed(2)}');
    }
    if (reasons.isEmpty) {
      return readability.errorMessage ?? 'rejected_unknown';
    }
    return reasons.join('+');
  }

  /// Emits structured debug telemetry for each evaluated frame (`kDebugMode` only).
  static void logFrameTelemetry({
    required String source,
    required KtpImageQualityMetrics imageMetrics,
    required KtpCropResult cropResult,
    required KtpModel model,
    required KtpReadabilityResult readability,
    KtpValidationOptions options = const KtpValidationOptions(),
  }) {
    if (!kDebugMode) return;
    final String cornerStatus = cropResult.corners != null
        ? 'detected_4_corners'
        : (cropResult.isAlreadyTightlyCropped
            ? 'already_cropped_id1'
            : 'not_detected');
    final String decision = readability.isValid ? 'PASS' : 'REJECT';
    final String reason = describeRejectionReason(
      model: model,
      readability: readability,
      options: options,
    );
    debugPrint(
      '[KTP_QUALITY] source=$source '
      'sharpness=${imageMetrics.sharpnessScore} '
      'glare=${imageMetrics.glareScore} '
      'brightness=${imageMetrics.brightnessScore} '
      'docConf=${cropResult.confidence.toStringAsFixed(2)} '
      'corners=$cornerStatus(${cropResult.method}) '
      'textConf=${model.textConfidence.toStringAsFixed(2)} '
      'fieldValConf=${model.fieldValidationConfidence.toStringAsFixed(2)} '
      'pipeConf=${model.pipelineConfidence.toStringAsFixed(2)} '
      'score=${model.confidenceScore.toStringAsFixed(2)} '
      'decision=$decision '
      'reason=$reason',
    );
  }
}
