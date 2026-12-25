import 'dart:io';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/ocr.dart';

import 'ktp_blur_detector_prototype.dart';

/// Isolated crop quality prototypes (outside `lib/`).
///
/// Production code (`lib/`), `pubspec.yaml`, UI, `KtpModel`, and public API
/// remain completely untouched.

class CropPrototypeResult {
  final File? outputFile;
  final String methodUsed;
  final String inputResolution;
  final String? outputResolution;
  final Map<String, int>? cropRect;
  final int elapsedMs;
  final int? rssAfterKb;
  final int? vmHwmPeakKb;
  final bool usedFallback;
  final String? note;

  const CropPrototypeResult({
    required this.outputFile,
    required this.methodUsed,
    required this.inputResolution,
    required this.outputResolution,
    required this.cropRect,
    required this.elapsedMs,
    required this.rssAfterKb,
    required this.vmHwmPeakKb,
    required this.usedFallback,
    this.note,
  });

  Map<String, dynamic> toJson() => {
        'method_used': methodUsed,
        'input_resolution': inputResolution,
        'output_resolution': outputResolution,
        'crop_rect': cropRect,
        'elapsed_ms': elapsedMs,
        'rss_after_mb':
            rssAfterKb == null ? null : (rssAfterKb! / 1024).toStringAsFixed(1),
        'vmhwm_peak_mb': vmHwmPeakKb == null
            ? null
            : (vmHwmPeakKb! / 1024).toStringAsFixed(1),
        'used_fallback': usedFallback,
        if (note != null) 'note': note,
      };
}

class FacePhotoCropPrototype {
  FacePhotoCropPrototype._();

  /// Candidate Face Photo Crop:
  /// - Proportional padding (default 5%, within 4–6%).
  /// - Soft aspect-ratio guard (`0.65` to `0.85`) by expanding the shorter
  ///   dimension symmetrically (never stretching or distorting the face).
  /// - Falls back to the standard 3:4 mathematical crop when color detection
  ///   is weak.
  static Future<CropPrototypeResult> cropWithPaddingAndGuard(
    File ktpImageFile, {
    double paddingRatio = 0.05,
    double minAspectRatio = 0.65,
    double maxAspectRatio = 0.85,
  }) async {
    final sw = Stopwatch()..start();
    var image = await img.decodeImageFile(ktpImageFile.absolute.path);
    if (image == null) {
      sw.stop();
      return CropPrototypeResult(
        outputFile: null,
        methodUsed: 'face_padding_guard',
        inputResolution: 'unknown',
        outputResolution: null,
        cropRect: null,
        elapsedMs: sw.elapsedMilliseconds,
        rssAfterKb: null,
        vmHwmPeakKb: null,
        usedFallback: true,
        note: 'Failed to decode input image.',
      );
    }

    image = img.bakeOrientation(image);
    final int width = image.width;
    final int height = image.height;
    final String inputRes = '${width}x$height';

    final int searchMinX = (width * 0.64).toInt();
    final int searchMaxX = (width * 0.96).toInt();
    final int searchMinY = (height * 0.22).toInt();
    final int searchMaxY = (height * 0.82).toInt();

    int foundMinX = width;
    int foundMaxX = 0;
    int foundMinY = height;
    int foundMaxY = 0;
    int coloredPixels = 0;

    for (int y = searchMinY; y < searchMaxY; y += 3) {
      for (int x = searchMinX; x < searchMaxX; x += 3) {
        final pixel = image.getPixel(x, y);
        final r = pixel.r.toInt();
        final g = pixel.g.toInt();
        final b = pixel.b.toInt();

        final bool isRedBg = (r > 130 && r > g * 1.6 && r > b * 1.6);
        final bool isDeepBlueBg = (b > 130 && b > r * 1.5 && b > g * 1.3);

        if (isRedBg || isDeepBlueBg) {
          coloredPixels++;
          if (x < foundMinX) foundMinX = x;
          if (x > foundMaxX) foundMaxX = x;
          if (y < foundMinY) foundMinY = y;
          if (y > foundMaxY) foundMaxY = y;
        }
      }
    }

    final int detectedW = foundMaxX - foundMinX;
    final int detectedH = foundMaxY - foundMinY;
    final bool detectedCluster = coloredPixels > 40 &&
        detectedW >= (width * 0.14) &&
        detectedH >= (height * 0.25);

    double left;
    double top;
    double cropW;
    double cropH;
    bool usedFallback = false;

    if (detectedCluster) {
      final double padX = detectedW * paddingRatio;
      final double padY = detectedH * paddingRatio;
      left = foundMinX - padX;
      top = foundMinY - padY;
      cropW = detectedW + (padX * 2);
      cropH = detectedH + (padY * 2);

      // Aspect-ratio guard: expand the shorter side symmetrically (no stretching).
      final double ratio = cropH > 0 ? cropW / cropH : 0.75;
      if (ratio < minAspectRatio) {
        final double targetW = cropH * minAspectRatio;
        left -= (targetW - cropW) / 2;
        cropW = targetW;
      } else if (ratio > maxAspectRatio) {
        final double targetH = cropW / maxAspectRatio;
        top -= (targetH - cropH) / 2;
        cropH = targetH;
      }
    } else {
      usedFallback = true;
      left = width * 0.700;
      top = height * 0.300;
      cropW = width * 0.210;
      cropH = height * 0.420;
    }

    final int x = left.round().clamp(0, width - 1);
    final int y = top.round().clamp(0, height - 1);
    final int w = cropW.round().clamp(1, width - x);
    final int h = cropH.round().clamp(1, height - y);

    final cropped = img.copyCrop(image, x: x, y: y, width: w, height: h);
    final outFile = File(
      '${ktpImageFile.parent.path}${Platform.pathSeparator}proto_face_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await outFile.writeAsBytes(img.encodeJpg(cropped, quality: 95));
    sw.stop();

    final mem = await _readProcStatus();
    return CropPrototypeResult(
      outputFile: outFile,
      methodUsed: usedFallback ? 'face_fallback_3x4' : 'face_padding_guard',
      inputResolution: inputRes,
      outputResolution: '${w}x$h',
      cropRect: {'x': x, 'y': y, 'w': w, 'h': h},
      elapsedMs: sw.elapsedMilliseconds,
      rssAfterKb: mem['vmRssKb'],
      vmHwmPeakKb: mem['vmHwmKb'],
      usedFallback: usedFallback,
      note: usedFallback
          ? 'Color cluster weak; fell back to standard 3:4 math rectangle.'
          : 'Applied ${(paddingRatio * 100).toStringAsFixed(0)}% padding and aspect guard [$minAspectRatio, $maxAspectRatio].',
    );
  }
}

class KtpDocumentCropPrototype {
  KtpDocumentCropPrototype._();

  static const double _id1AspectRatio = 1.5858;

  /// Candidate KTP Document Crop:
  /// 1. Runs lightweight blur detection (`KtpBlurDetectorPrototype`).
  /// 2. Attempts 4-point perspective warp via `DocumentCropper` with shared
  ///    `recognizeFile`.
  /// 3. Validates aspect ratio (`1.5858 ± 15%`) and edge text retention
  ///    (`>= 85%`); falls back to `KtpExtractor.cropImageForKtp` when checks fail.
  static Future<CropPrototypeResult> cropWithBlurAndBoundaryGuard(
    File ktpImageFile,
  ) async {
    final sw = Stopwatch()..start();
    final orig = await img.decodeImageFile(ktpImageFile.absolute.path);
    final String inputRes =
        orig == null ? 'unknown' : '${orig.width}x${orig.height}';

    final blur = await KtpBlurDetectorPrototype.evaluateFile(ktpImageFile);
    if (blur != null && blur.category == BlurCategory.blurry) {
      sw.stop();
      final mem = await _readProcStatus();
      return CropPrototypeResult(
        outputFile: null,
        methodUsed: 'blur_gate_rejected',
        inputResolution: inputRes,
        outputResolution: null,
        cropRect: null,
        elapsedMs: sw.elapsedMilliseconds,
        rssAfterKb: mem['vmRssKb'],
        vmHwmPeakKb: mem['vmHwmKb'],
        usedFallback: true,
        note:
            'Image flagged as blurry (VoL=${blur.laplacianVariance.toStringAsFixed(1)}).',
      );
    }

    final RecognizedText originalOcr = await recognizeFile(ktpImageFile);
    final File? warped = await DocumentCropper.cropDocumentWithRecognizedText(
      ktpImageFile,
      SmartDocumentType.ktp,
      originalOcr,
    );

    if (warped != null) {
      final decodedWarped = await img.decodeImageFile(warped.absolute.path);
      final double? aspect = (decodedWarped != null && decodedWarped.height > 0)
          ? decodedWarped.width / decodedWarped.height
          : null;
      final bool aspectOk = aspect != null &&
          aspect >= _id1AspectRatio * 0.85 &&
          aspect <= _id1AspectRatio * 1.15;

      final RecognizedText warpedOcr = await recognizeFile(warped);
      final double retention =
          _tokenRetention(originalOcr.text, warpedOcr.text);
      if (aspectOk && retention >= 0.85) {
        sw.stop();
        final mem = await _readProcStatus();
        return CropPrototypeResult(
          outputFile: warped,
          methodUsed: 'perspective_warp_4pt',
          inputResolution: inputRes,
          outputResolution: decodedWarped == null
              ? null
              : '${decodedWarped.width}x${decodedWarped.height}',
          cropRect: null,
          elapsedMs: sw.elapsedMilliseconds,
          rssAfterKb: mem['vmRssKb'],
          vmHwmPeakKb: mem['vmHwmKb'],
          usedFallback: false,
          note:
              'Aspect=${aspect.toStringAsFixed(3)}, textRetention=${(retention * 100).toStringAsFixed(1)}%.',
        );
      }
    }

    // Fallback to existing cropImageForKtp when warp or boundary check fails.
    final File? fallback = await KtpExtractor.cropImageForKtp(ktpImageFile);
    final decodedFb =
        fallback == null ? null : await img.decodeImageFile(fallback.path);
    sw.stop();
    final mem = await _readProcStatus();
    return CropPrototypeResult(
      outputFile: fallback,
      methodUsed: 'fallback_cropImageForKtp',
      inputResolution: inputRes,
      outputResolution:
          decodedFb == null ? null : '${decodedFb.width}x${decodedFb.height}',
      cropRect: null,
      elapsedMs: sw.elapsedMilliseconds,
      rssAfterKb: mem['vmRssKb'],
      vmHwmPeakKb: mem['vmHwmKb'],
      usedFallback: true,
      note: '4-point warp failed or did not pass boundary validation.',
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

Future<Map<String, int?>> _readProcStatus() async {
  if (!(Platform.isAndroid || Platform.isLinux)) {
    return {'vmRssKb': null, 'vmHwmKb': null};
  }
  try {
    final status = await File('/proc/self/status').readAsString();
    int? vmRss;
    int? vmHwm;
    for (final line in status.split('\n')) {
      if (line.startsWith('VmRSS:')) {
        vmRss = _parseKb(line);
      } else if (line.startsWith('VmHWM:')) {
        vmHwm = _parseKb(line);
      }
    }
    return {'vmRssKb': vmRss, 'vmHwmKb': vmHwm};
  } catch (_) {
    return {'vmRssKb': null, 'vmHwmKb': null};
  }
}

int? _parseKb(String line) {
  final m = RegExp(r'(\d+)').firstMatch(line);
  return m == null ? null : int.tryParse(m.group(1)!);
}
