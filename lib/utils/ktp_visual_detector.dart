import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:image/image.dart' as img;

import '../models/ktp_crop_result.dart';
import 'document_cropper.dart';
import 'utils.dart';

/// OCR-free KTP card detector, perspective cropper, and visual pasfoto-side analyzer.
///
/// Implements Stage 2 (EXIF/orientation normalization + physical quad detection)
/// and Stage 3 (ID-1 1.5858:1 perspective rectification with safe padding) without
/// running OCR first. Never forces an implausible crop.
class KtpVisualDetector {
  KtpVisualDetector._();

  /// Lightweight OCR-free KTP card quadrilateral detector for live camera frames.
  ///
  /// Reuses the same multi-cue mask and 4-edge ray-refinement pipeline as
  /// [detectAndCrop] at compact tracking resolution (`<= 320px`) with an
  /// additional interior texture/color gate to avoid locking onto blank walls,
  /// keyboards, or non-KTP objects when OCR is not running on every frame.
  static ({CardCorners corners, double confidence, int approxAngleDeg})?
      detectLiveCardQuad(img.Image uprightRoi) {
    if (uprightRoi.width < 120 || uprightRoi.height < 75) {
      return null;
    }
    return _detectCardQuadVisual(
      uprightRoi,
      refineMaxDim: 320,
      minCardWidth: max(72.0, uprightRoi.width * 0.24),
      minCardHeight: max(45.0, uprightRoi.height * 0.22),
      maxAreaFrac: 0.94,
      requireKtpAppearance: true,
    );
  }

  /// Detects and rectifies an ID-1 KTP card inside [imageFile] using purely
  /// visual/geometric image processing (zero OCR dependency).
  ///
  /// When [saveNormalizedDebugFile] is `true`, also persists the EXIF-baked
  /// source image and populates dimension/timing metadata for the visual inspector.
  static Future<KtpCropResult> detectAndCrop(
    File imageFile, {
    bool saveNormalizedDebugFile = false,
  }) async {
    final Stopwatch sw = Stopwatch()..start();
    try {
      final decodedRaw = await img.decodeImageFile(imageFile.absolute.path);
      if (decodedRaw == null) {
        sw.stop();
        const reason = 'Gambar gagal didekode; menggunakan gambar asli.';
        return KtpCropResult(
          detected: false,
          croppedFile: null,
          inputFile: imageFile,
          method: 'fallback_original',
          statusMessage: reason,
          fallbackReason: reason,
          cropDurationMs: sw.elapsedMilliseconds,
        );
      }

      // Stage 1: Normalize EXIF orientation before any geometric analysis
      final img.Image upright = img.bakeOrientation(decodedRaw);
      final int imgW = upright.width;
      final int imgH = upright.height;
      File? normalizedDebugFile;
      if (saveNormalizedDebugFile) {
        normalizedDebugFile = await _writeTempJpg(
          upright,
          imageFile.parent.path,
          prefix: 'ktp_dbg_norm',
        );
      }

      if (imgW < 240 || imgH < 150) {
        sw.stop();
        const reason = 'Resolusi gambar terlalu kecil untuk crop KTP.';
        return KtpCropResult(
          detected: false,
          croppedFile: null,
          inputFile: imageFile,
          method: 'fallback_original',
          statusMessage: reason,
          fallbackReason: reason,
          normalizedFile: normalizedDebugFile,
          sourceWidth: imgW,
          sourceHeight: imgH,
          cropDurationMs: sw.elapsedMilliseconds,
        );
      }

      // Fast-path A: Input is already a tightly-cropped ID-1 landscape card
      final double srcRatio = imgW / imgH;
      if (srcRatio >= 1.38 &&
          srcRatio <= 1.82 &&
          _looksLikeTightId1Card(upright)) {
        sw.stop();
        return KtpCropResult(
          detected: true,
          croppedFile: null,
          inputFile: imageFile,
          isAlreadyTightlyCropped: true,
          confidence: 0.90,
          method: 'already_cropped_id1',
          statusMessage:
              'Gambar sudah ter-crop sesuai proporsi KTP (ID-1); gambar asli dipertahankan.',
          fallbackReason: 'Sudah ter-crop ID-1; tidak perlu re-crop.',
          normalizedFile: normalizedDebugFile,
          sourceWidth: imgW,
          sourceHeight: imgH,
          croppedWidth: imgW,
          croppedHeight: imgH,
          cropDurationMs: sw.elapsedMilliseconds,
        );
      }

      // Fast-path B: Input is already tightly-cropped portrait ID-1 (90° or 270°)
      final double invRatio = imgH / imgW;
      if (invRatio >= 1.38 &&
          invRatio <= 1.82 &&
          _looksLikeTightId1Card(upright, rotated90: true)) {
        final img.Image rotated = img.copyRotate(upright, angle: 90);
        final File? rotFile = await _writeTempJpg(
          rotated,
          imageFile.parent.path,
          prefix: 'ktp_rot90',
        );
        if (rotFile != null) {
          sw.stop();
          return KtpCropResult(
            detected: true,
            croppedFile: rotFile,
            inputFile: imageFile,
            orientationDegrees: 90,
            confidence: 0.88,
            method: 'rotated_id1',
            statusMessage:
                'Kartu potret 90°/270° terdeteksi penuh dan diluruskan ke rasio ID-1.',
            normalizedFile: normalizedDebugFile,
            sourceWidth: imgW,
            sourceHeight: imgH,
            croppedWidth: rotated.width,
            croppedHeight: rotated.height,
            cropDurationMs: sw.elapsedMilliseconds,
          );
        }
      }

      // Stage 2: OCR-free multi-cue 4-corner card quad detection
      final detectedQuad = _detectCardQuadVisual(upright);
      if (detectedQuad == null) {
        sw.stop();
        const reason =
            'Batas 4 sudut KTP belum meyakinkan secara visual; menggunakan gambar asli.';
        return KtpCropResult(
          detected: false,
          croppedFile: null,
          inputFile: imageFile,
          method: 'fallback_original',
          statusMessage: reason,
          fallbackReason: reason,
          normalizedFile: normalizedDebugFile,
          sourceWidth: imgW,
          sourceHeight: imgH,
          cropDurationMs: sw.elapsedMilliseconds,
        );
      }

      // Stage 3: Safe padded perspective transform into upright ID-1 (1.5858:1)
      final CardCorners paddedQuad = _applySafePadding(
        detectedQuad.corners,
        imgW: imgW.toDouble(),
        imgH: imgH.toDouble(),
        padFraction: 0.025,
      );

      final File? rectifiedFile = await DocumentCropper.rectifyCardQuad(
        image: upright,
        parentDir: imageFile.parent.path,
        corners: paddedQuad,
        forceAspectRatio: 1.5858,
        filePrefix: 'ktp_crop',
      );

      if (rectifiedFile == null) {
        sw.stop();
        const reason = 'Rectification gagal; mempertahankan gambar asli.';
        return KtpCropResult(
          detected: false,
          croppedFile: null,
          inputFile: imageFile,
          method: 'fallback_original',
          corners: paddedQuad,
          statusMessage: reason,
          fallbackReason: reason,
          normalizedFile: normalizedDebugFile,
          sourceWidth: imgW,
          sourceHeight: imgH,
          cropDurationMs: sw.elapsedMilliseconds,
        );
      }

      int? rectW;
      int? rectH;
      if (saveNormalizedDebugFile) {
        final decodedRect =
            await img.decodeImageFile(rectifiedFile.absolute.path);
        rectW = decodedRect?.width;
        rectH = decodedRect?.height;
      }
      sw.stop();
      return KtpCropResult(
        detected: true,
        croppedFile: rectifiedFile,
        inputFile: imageFile,
        orientationDegrees: detectedQuad.approxAngleDeg,
        confidence: detectedQuad.confidence,
        method: 'visual_quad',
        corners: paddedQuad,
        statusMessage: '4 sudut KTP terdeteksi & direktifikasi ke rasio ID-1.',
        normalizedFile: normalizedDebugFile,
        sourceWidth: imgW,
        sourceHeight: imgH,
        croppedWidth: rectW,
        croppedHeight: rectH,
        cropDurationMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      final reason = 'Deteksi visual mengalami kendala: $e';
      return KtpCropResult(
        detected: false,
        croppedFile: null,
        inputFile: imageFile,
        method: 'fallback_original',
        statusMessage: reason,
        fallbackReason: reason,
        cropDurationMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// Visual pasfoto-side estimator on an ID-1 landscape card image (`w > h`).
  ///
  /// Returns `'right'` (upright `0°`), `'left'` (likely `180°` upside-down),
  /// or `'unknown'` when neither side shows a strong pasfoto/layout signature.
  static ({String pasfotoSide, double rightScore, double leftScore})
      analyzeUprightVsInvertedVisual(img.Image landscapeCard) {
    final int w = landscapeCard.width;
    final int h = landscapeCard.height;
    if (w < 100 || h < 60) {
      return (pasfotoSide: 'unknown', rightScore: 0.0, leftScore: 0.0);
    }

    ({int vivid, int dense, int total}) measurePasfotoZone(
      int x0,
      int x1,
      int y0,
      int y1,
    ) {
      int vividCount = 0;
      int denseCount = 0;
      int total = 0;
      for (int y = y0; y < y1; y += 3) {
        for (int x = x0; x < x1; x += 3) {
          total++;
          final p = landscapeCard.getPixel(x, y);
          final r = p.r.toInt();
          final g = p.g.toInt();
          final b = p.b.toInt();
          final double luma = 0.299 * r + 0.587 * g + 0.114 * b;
          // Red pasfoto backdrop (works in dim & bright light)
          final bool isRedBg = r > 95 && r > g * 1.45 && r > b * 1.45;
          // Deep/navy blue pasfoto backdrop — strictly excludes light-cyan KTP card plastic
          final bool isDeepBlueBg =
              b > 55 && b > r * 2.0 && b > g * 1.65 && (r + g) < b * 1.30;
          // Portrait skin/hair/clothing fill (not bright cyan card plastic)
          final bool isPortraitPixel = isRedBg ||
              isDeepBlueBg ||
              luma < 85 ||
              (r > g + 14 && g >= b && luma < 200);
          if (isRedBg || isDeepBlueBg) {
            vividCount++;
          }
          if (isPortraitPixel) {
            denseCount++;
          }
        }
      }
      return (vivid: vividCount, dense: denseCount, total: max(total, 1));
    }

    // Standard 0° upright KTP has pasfoto in right box (X: 65..94%, Y: 20..72%);
    // 180° upside-down KTP moves pasfoto into left box (X: 6..35%, Y: 28..80%).
    final rightStats = measurePasfotoZone(
      (w * 0.65).round(),
      (w * 0.94).round(),
      (h * 0.20).round(),
      (h * 0.72).round(),
    );
    final leftStats = measurePasfotoZone(
      (w * 0.06).round(),
      (w * 0.35).round(),
      (h * 0.28).round(),
      (h * 0.80).round(),
    );

    final double rightDenseFrac = rightStats.dense / rightStats.total;
    final double leftDenseFrac = leftStats.dense / leftStats.total;

    final double rightScore = rightStats.vivid + (rightDenseFrac * 100.0);
    final double leftScore = leftStats.vivid + (leftDenseFrac * 100.0);

    final bool strongRightVivid =
        rightStats.vivid >= 25 && rightStats.vivid > leftStats.vivid * 1.6;
    final bool strongLeftVivid =
        leftStats.vivid >= 25 && leftStats.vivid > rightStats.vivid * 1.6;
    final bool strongRightDense =
        rightDenseFrac >= 0.48 && rightDenseFrac > leftDenseFrac + 0.20;
    final bool strongLeftDense =
        leftDenseFrac >= 0.48 && leftDenseFrac > rightDenseFrac + 0.20;

    if ((strongLeftVivid && leftDenseFrac >= rightDenseFrac) ||
        (strongLeftDense && leftStats.vivid >= rightStats.vivid * 0.7)) {
      return (
        pasfotoSide: 'left',
        rightScore: rightScore,
        leftScore: leftScore,
      );
    }
    if ((strongRightVivid && rightDenseFrac >= leftDenseFrac) ||
        (strongRightDense && rightStats.vivid >= leftStats.vivid * 0.7)) {
      return (
        pasfotoSide: 'right',
        rightScore: rightScore,
        leftScore: leftScore,
      );
    }
    if (leftScore > rightScore * 1.5 &&
        (leftStats.vivid >= 20 || leftDenseFrac >= 0.45)) {
      return (
        pasfotoSide: 'left',
        rightScore: rightScore,
        leftScore: leftScore,
      );
    }
    if (rightScore > leftScore * 1.5 &&
        (rightStats.vivid >= 20 || rightDenseFrac >= 0.45)) {
      return (
        pasfotoSide: 'right',
        rightScore: rightScore,
        leftScore: leftScore,
      );
    }
    return (
      pasfotoSide: 'unknown',
      rightScore: rightScore,
      leftScore: leftScore,
    );
  }

  static bool _looksLikeTightId1Card(
    img.Image image, {
    bool rotated90 = false,
  }) {
    final int w = image.width;
    final int h = image.height;
    // Sample edge vs interior: on a tightly cropped KTP, interior plastic reaches near borders
    // AND interior contains both card-body pixels and meaningful ink/photo variance.
    double interiorCardHits = 0;
    int interiorTotal = 0;
    final List<double> lumas = [];

    for (int yi = 1; yi <= 7; yi++) {
      for (int xi = 1; xi <= 7; xi++) {
        final int x = (w * xi / 8.0).round().clamp(0, w - 1);
        final int y = (h * yi / 8.0).round().clamp(0, h - 1);
        final p = image.getPixel(x, y);
        final double luma = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        lumas.add(luma);
        interiorTotal++;
        final int r = p.r.toInt();
        final int g = p.g.toInt();
        final int b = p.b.toInt();
        final bool plastic = (b - r >= 4 && luma >= 55) ||
            (luma >= 95 && (r - b) <= 38) ||
            (r > 120 && r - g > 25 && r - b > 25);
        if (plastic) interiorCardHits++;
      }
    }

    if (interiorTotal == 0 || interiorCardHits / interiorTotal < 0.60) {
      return false;
    }

    // Must have realistic contrast (not a blank colored wall)
    final double meanLuma = lumas.reduce((a, b) => a + b) / lumas.length;
    double variance = 0;
    for (final l in lumas) {
      variance += (l - meanLuma) * (l - meanLuma);
    }
    variance /= lumas.length;
    if (variance < 35.0) return false;

    // Check border plastic continuity (not surrounded by dark frame on all sides)
    int edgePlastic = 0;
    int edgeTotal = 0;
    for (final frac in [0.15, 0.35, 0.50, 0.65, 0.85]) {
      for (final pt in [
        ((w * frac).round(), (h * 0.03).round()),
        ((w * frac).round(), (h * 0.97).round()),
        ((w * 0.03).round(), (h * frac).round()),
        ((w * 0.97).round(), (h * frac).round()),
      ]) {
        final p = image.getPixel(pt.$1, pt.$2);
        final double luma = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        edgeTotal++;
        if (luma >= 85 && (p.r - p.b) <= 42) edgePlastic++;
      }
    }
    return edgePlastic >= (edgeTotal * 0.65);
  }

  static ({CardCorners corners, double confidence, int approxAngleDeg})?
      _detectCardQuadVisual(
    img.Image upright, {
    int refineMaxDim = 960,
    double minCardWidth = 240.0,
    double minCardHeight = 150.0,
    double maxAreaFrac = 0.90,
    bool requireKtpAppearance = false,
  }) {
    final int fullW = upright.width;
    final int fullH = upright.height;

    // Downsample high-res camera photos once to <= refineMaxDim, then derive 320px
    // mask image from refImg instead of scanning 8-12MP twice.
    final double refScale = max(fullW, fullH) > refineMaxDim
        ? refineMaxDim / max(fullW, fullH).toDouble()
        : 1.0;
    final int refW = max(120, (fullW * refScale).round());
    final int refH = max(120, (fullH * refScale).round());
    final img.Image refImg = refScale < 1.0
        ? img.copyResize(upright,
            width: refW, height: refH, interpolation: img.Interpolation.linear)
        : upright;

    const int maxWorkDim = 320;
    final double workFromRefScale = max(refW, refH) > maxWorkDim
        ? maxWorkDim / max(refW, refH).toDouble()
        : 1.0;
    final int workW = max(60, (refW * workFromRefScale).round());
    final int workH = max(60, (refH * workFromRefScale).round());
    final img.Image work = workFromRefScale < 1.0
        ? img.copyResize(refImg,
            width: workW,
            height: workH,
            interpolation: img.Interpolation.linear)
        : refImg;

    // Measure exterior border color profile (outer 4% ring)
    final List<int> borderR = [];
    final List<int> borderG = [];
    final List<int> borderB = [];
    for (int x = 0; x < workW; x += 4) {
      for (final y in [2, workH - 3]) {
        final p = work.getPixel(x, y);
        borderR.add(p.r.toInt());
        borderG.add(p.g.toInt());
        borderB.add(p.b.toInt());
      }
    }
    for (int y = 0; y < workH; y += 4) {
      for (final x in [2, workW - 3]) {
        final p = work.getPixel(x, y);
        borderR.add(p.r.toInt());
        borderG.add(p.g.toInt());
        borderB.add(p.b.toInt());
      }
    }
    borderR.sort();
    borderG.sort();
    borderB.sort();
    final int bgR = borderR[borderR.length ~/ 2];
    final int bgG = borderG[borderG.length ~/ 2];
    final int bgB = borderB[borderB.length ~/ 2];
    final double bgLuma = 0.299 * bgR + 0.587 * bgG + 0.114 * bgB;

    // Build candidate masks:
    // 1) Plastic foreground distinct from outer border + cyan/pasfoto cues
    // 2) Cyan + pasfoto strict saliency fallback (helps on light/patterned desks)
    final maskPrimary = List<int>.filled(workW * workH, 0);
    final maskPlastic = List<int>.filled(workW * workH, 0);

    for (int y = 0; y < workH; y++) {
      for (int x = 0; x < workW; x++) {
        final p = work.getPixel(x, y);
        final int r = p.r.toInt();
        final int g = p.g.toInt();
        final int b = p.b.toInt();
        final double luma = 0.299 * r + 0.587 * g + 0.114 * b;

        final bool isCyanOrNeutralCard =
            ((b - r >= 6 && luma >= 55) || (luma >= 95 && (r - b) <= 36));
        final bool isPhotoCluster = (r >= 120 && r - g >= 28 && r - b >= 28) ||
            (b >= 120 && b - r >= 24 && b - g >= 14);
        final int bgDiff = (r - bgR).abs() + (g - bgG).abs() + (b - bgB).abs();
        final bool distinctFromBorder =
            bgDiff >= 38 || (luma - bgLuma).abs() >= 22.0;

        if ((isCyanOrNeutralCard || isPhotoCluster) && distinctFromBorder) {
          maskPrimary[y * workW + x] = 1;
        }
        if ((b - r >= 8 && luma >= 60) || isPhotoCluster) {
          maskPlastic[y * workW + x] = 1;
        }
      }
    }

    // Try component extraction on primary mask first, then cyan+photo mask if primary merged or empty
    final List<
            ({double cx, double cy, double wUv, double hUv, double angleRad})>
        seedHypotheses = [];

    for (final rawMask in [maskPrimary, maskPlastic]) {
      final cleaned = _morphOpen(rawMask, workW, workH);
      final comp = _largestPlausibleComponent(
        cleaned,
        workW,
        workH,
        maxAreaFrac: maxAreaFrac,
      );
      if (comp != null) {
        seedHypotheses.add(comp);
      }
    }

    if (seedHypotheses.isEmpty) return null;

    final double workToRef = refW / workW.toDouble();
    final double refToFull = fullW / refW.toDouble();

    ({CardCorners corners, double confidence, int approxAngleDeg})? bestResult;

    for (final seed in seedHypotheses) {
      // If component is roughly vertical in UV space, align long side along U
      double angleRad = seed.angleRad;
      double estW = seed.wUv * workToRef;
      double estH = seed.hUv * workToRef;
      if (estH > estW * 1.05) {
        angleRad += pi / 2.0;
        final tmp = estW;
        estW = estH;
        estH = tmp;
      }

      // Snap near-ID-1 proportions gently so edge scan covers full card boundaries
      final double clampedH = max(estH, estW / 1.78);
      final double clampedW = max(estW, clampedH * 1.48);

      final refinedRef = _fitAndValidateQuadOnEdges(
        image: refImg,
        cx: seed.cx * workToRef,
        cy: seed.cy * workToRef,
        cardW: clampedW,
        cardH: clampedH,
        angleRad: angleRad,
        requireKtpAppearance: requireKtpAppearance,
      );
      if (refinedRef == null) continue;

      final fullCorners = CardCorners(
        topLeft: refinedRef.corners.topLeft * refToFull,
        topRight: refinedRef.corners.topRight * refToFull,
        bottomRight: refinedRef.corners.bottomRight * refToFull,
        bottomLeft: refinedRef.corners.bottomLeft * refToFull,
      );

      final double fW = ((fullCorners.topRight - fullCorners.topLeft).distance +
              (fullCorners.bottomRight - fullCorners.bottomLeft).distance) /
          2.0;
      final double fH =
          ((fullCorners.bottomLeft - fullCorners.topLeft).distance +
                  (fullCorners.bottomRight - fullCorners.topRight).distance) /
              2.0;
      if (fW < minCardWidth || fH < minCardHeight) continue;

      int deg = (angleRad * 180.0 / pi).round() % 360;
      if (deg < 0) deg += 360;
      // Bucket to nearest 90° canonical orientation only for reporting
      final int snapped90 = (((deg + 45) ~/ 90) * 90) % 360;

      if (bestResult == null || refinedRef.confidence > bestResult.confidence) {
        bestResult = (
          corners: fullCorners,
          confidence: refinedRef.confidence,
          approxAngleDeg: snapped90,
        );
      }
    }

    return bestResult;
  }

  static List<int> _morphOpen(List<int> src, int w, int h) {
    // 3x3 erosion followed by 3x3 dilation to drop thin background tendrils
    final eroded = List<int>.filled(w * h, 0);
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        int sum = 0;
        for (int dy = -1; dy <= 1; dy++) {
          for (int dx = -1; dx <= 1; dx++) {
            sum += src[(y + dy) * w + (x + dx)];
          }
        }
        if (sum >= 7) eroded[y * w + x] = 1;
      }
    }
    final dilated = List<int>.filled(w * h, 0);
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        int found = 0;
        for (int dy = -1; dy <= 1; dy++) {
          for (int dx = -1; dx <= 1; dx++) {
            if (eroded[(y + dy) * w + (x + dx)] == 1) {
              found = 1;
              break;
            }
          }
          if (found == 1) break;
        }
        dilated[y * w + x] = found;
      }
    }
    return dilated;
  }

  static ({double cx, double cy, double wUv, double hUv, double angleRad})?
      _largestPlausibleComponent(
    List<int> mask,
    int w,
    int h, {
    double maxAreaFrac = 0.90,
  }) {
    final visited = List<int>.filled(w * h, 0);
    final int totalArea = w * h;
    double bestScore = -1.0;
    List<int>? bestPixels;

    for (int i = 0; i < totalArea; i++) {
      if (mask[i] == 0 || visited[i] == 1) continue;
      final queue = Queue<int>()..add(i);
      visited[i] = 1;
      final comp = <int>[];
      int minX = w, maxX = 0, minY = h, maxY = 0;

      while (queue.isNotEmpty) {
        final idx = queue.removeFirst();
        comp.add(idx);
        final int px = idx % w;
        final int py = idx ~/ w;
        if (px < minX) minX = px;
        if (px > maxX) maxX = px;
        if (py < minY) minY = py;
        if (py > maxY) maxY = py;

        if (px > 0 && mask[idx - 1] == 1 && visited[idx - 1] == 0) {
          visited[idx - 1] = 1;
          queue.add(idx - 1);
        }
        if (px < w - 1 && mask[idx + 1] == 1 && visited[idx + 1] == 0) {
          visited[idx + 1] = 1;
          queue.add(idx + 1);
        }
        if (py > 0 && mask[idx - w] == 1 && visited[idx - w] == 0) {
          visited[idx - w] = 1;
          queue.add(idx - w);
        }
        if (py < h - 1 && mask[idx + w] == 1 && visited[idx + w] == 0) {
          visited[idx + w] = 1;
          queue.add(idx + w);
        }
      }

      final double areaFrac = comp.length / totalArea;
      // Card must cover a realistic slice of frame
      if (areaFrac < 0.04 || areaFrac > maxAreaFrac) continue;

      final double boxW = (maxX - minX + 1).toDouble();
      final double boxH = (maxY - minY + 1).toDouble();
      final double fillRatio = comp.length / max(1.0, boxW * boxH);
      if (fillRatio < 0.42) continue;

      final double score = comp.length * fillRatio;
      if (score > bestScore) {
        bestScore = score;
        bestPixels = comp;
      }
    }

    if (bestPixels == null || bestPixels.length < 40) return null;

    // PCA on component coordinates to obtain center, major orientation, and UV span
    double sumX = 0, sumY = 0;
    for (final idx in bestPixels) {
      sumX += (idx % w);
      sumY += (idx ~/ w);
    }
    final double cx = sumX / bestPixels.length;
    final double cy = sumY / bestPixels.length;

    double sXX = 0, sYY = 0, sXY = 0;
    for (final idx in bestPixels) {
      final double dx = (idx % w) - cx;
      final double dy = (idx ~/ w) - cy;
      sXX += dx * dx;
      sYY += dy * dy;
      sXY += dx * dy;
    }

    final double angleRad = 0.5 * atan2(2.0 * sXY, sXX - sYY);
    final double cosT = cos(angleRad);
    final double sinT = sin(angleRad);

    double minU = double.infinity, maxU = -double.infinity;
    double minV = double.infinity, maxV = -double.infinity;
    for (final idx in bestPixels) {
      final double dx = (idx % w) - cx;
      final double dy = (idx ~/ w) - cy;
      final double u = dx * cosT + dy * sinT;
      final double v = -dx * sinT + dy * cosT;
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }

    return (
      cx: cx,
      cy: cy,
      wUv: maxU - minU,
      hUv: maxV - minV,
      angleRad: angleRad,
    );
  }

  static ({CardCorners corners, double confidence})?
      _fitAndValidateQuadOnEdges({
    required img.Image image,
    required double cx,
    required double cy,
    required double cardW,
    required double cardH,
    required double angleRad,
    bool requireKtpAppearance = false,
  }) {
    final int imgW = image.width;
    final int imgH = image.height;
    if (cardW < 80 || cardH < 50) return null;

    final double cosT = cos(angleRad);
    final double sinT = sin(angleRad);
    final double ux = cosT;
    final double uy = sinT;
    final double vx = -sinT;
    final double vy = cosT;

    // Sample interior card luminance (upper-median to ignore dark text strokes)
    final List<double> intLumas = [];
    for (double fv = -0.25; fv <= 0.25; fv += 0.12) {
      for (double fu = -0.25; fu <= 0.25; fu += 0.12) {
        final int px = (cx + fu * cardW * ux + fv * cardH * vx).round();
        final int py = (cy + fu * cardW * uy + fv * cardH * vy).round();
        if (px >= 0 && px < imgW && py >= 0 && py < imgH) {
          final p = image.getPixel(px, py);
          intLumas.add(0.299 * p.r + 0.587 * p.g + 0.114 * p.b);
        }
      }
    }
    if (intLumas.isEmpty) return null;
    intLumas.sort();
    final double cardBaseLuma = intLumas[
        (intLumas.length * 0.65).floor().clamp(0, intLumas.length - 1)];
    if (cardBaseLuma < 50.0) return null;

    double lumaAt(int x, int y) {
      final p = image.getPixel(x, y);
      return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
    }

    int colorDelta(img.Pixel a, img.Pixel b) =>
        (a.r - b.r).abs().toInt() +
        (a.g - b.g).abs().toInt() +
        (a.b - b.b).abs().toInt();

    bool isPlasticPixel(img.Pixel p) {
      final int r = p.r.toInt();
      final int g = p.g.toInt();
      final int b = p.b.toInt();
      final double luma = 0.299 * r + 0.587 * g + 0.114 * b;
      return (b - r >= 6 && luma >= 55) ||
          (luma >= max(75.0, cardBaseLuma * 0.62) &&
              (luma - cardBaseLuma).abs() <= 68 &&
              (r - b) <= 42);
    }

    const int numRays = 29;
    List<Offset> scanSide({
      required bool horizontalEdge,
      required double sign,
    }) {
      final pts = <Offset>[];
      final double span = horizontalEdge ? cardW * 0.74 : cardH * 0.70;
      final double halfSpan = span / 2.0;
      final double dim = horizontalEdge ? cardH : cardW;
      final int startOut = (dim * 0.22).round();
      final int endIn = (dim * 0.18).round();
      final int totalSteps = startOut + endIn;

      for (int i = 0; i < numRays; i++) {
        final double along = -halfSpan + (span * i) / (numRays - 1);
        final double baseX = horizontalEdge
            ? cx + along * ux + sign * (cardH / 2.0) * vx
            : cx + sign * (cardW / 2.0) * ux + along * vx;
        final double baseY = horizontalEdge
            ? cy + along * uy + sign * (cardH / 2.0) * vy
            : cy + sign * (cardW / 2.0) * uy + along * vy;

        final double inX = horizontalEdge ? -sign * vx : -sign * ux;
        final double inY = horizontalEdge ? -sign * vy : -sign * uy;
        final double sx = baseX - startOut * inX;
        final double sy = baseY - startOut * inY;

        double bestGrad = 0.0;
        Offset? bestPt;

        for (int step = 2; step < totalSteps - 3; step++) {
          final int rx = (sx + step * inX).round();
          final int ry = (sy + step * inY).round();
          final int px2 = (sx + (step - 2) * inX).round();
          final int py2 = (sy + (step - 2) * inY).round();
          final int nx1 = (sx + (step + 1) * inX).round();
          final int ny1 = (sy + (step + 1) * inY).round();
          final int nx2 = (sx + (step + 2) * inX).round();
          final int ny2 = (sy + (step + 2) * inY).round();

          if (rx < 0 ||
              rx >= imgW ||
              ry < 0 ||
              ry >= imgH ||
              px2 < 0 ||
              px2 >= imgW ||
              py2 < 0 ||
              py2 >= imgH ||
              nx1 < 0 ||
              nx1 >= imgW ||
              ny1 < 0 ||
              ny1 >= imgH ||
              nx2 < 0 ||
              nx2 >= imgW ||
              ny2 < 0 ||
              ny2 >= imgH) {
            continue;
          }

          final pPrev = image.getPixel(px2, py2);
          final pCur = image.getPixel(rx, ry);
          final p1 = image.getPixel(nx1, ny1);
          final p2 = image.getPixel(nx2, ny2);

          final bool insideNow =
              isPlasticPixel(pCur) && isPlasticPixel(p1) && isPlasticPixel(p2);
          if (!insideNow) continue;

          final int cDelta = colorDelta(pCur, pPrev);
          final double lDelta = (lumaAt(rx, ry) - lumaAt(px2, py2)).abs();
          final bool outsideBefore = !isPlasticPixel(pPrev);

          if (outsideBefore && cDelta >= 22) {
            bestPt = Offset(rx.toDouble(), ry.toDouble());
            break;
          }
          if (cDelta >= 44 && lDelta > bestGrad) {
            bestGrad = lDelta;
            bestPt = Offset(rx.toDouble(), ry.toDouble());
          }
        }
        if (bestPt != null) pts.add(bestPt);
      }
      return pts;
    }

    final topPts = scanSide(horizontalEdge: true, sign: -1.0);
    final botPts = scanSide(horizontalEdge: true, sign: 1.0);
    final leftPts = scanSide(horizontalEdge: false, sign: -1.0);
    final rightPts = scanSide(horizontalEdge: false, sign: 1.0);

    if (topPts.length < 7 ||
        botPts.length < 7 ||
        leftPts.length < 7 ||
        rightPts.length < 7) {
      return null;
    }

    final bool uIsHorizontal = ux.abs() >= uy.abs();
    final topFit = fitRobustLine(topPts, vertical: !uIsHorizontal);
    final botFit = fitRobustLine(botPts, vertical: !uIsHorizontal);
    final leftFit = fitRobustLine(leftPts, vertical: uIsHorizontal);
    final rightFit = fitRobustLine(rightPts, vertical: uIsHorizontal);
    if (topFit == null ||
        botFit == null ||
        leftFit == null ||
        rightFit == null) {
      return null;
    }

    Offset? intersect(
      MapEntry<double, double> hLine,
      MapEntry<double, double> vLine,
    ) {
      final double denom = 1.0 - hLine.key * vLine.key;
      if (denom.abs() < 0.05) return null;
      final double y = (hLine.key * vLine.value + hLine.value) / denom;
      final double x = vLine.key * y + vLine.value;
      return Offset(x, y);
    }

    final tl =
        uIsHorizontal ? intersect(topFit, leftFit) : intersect(leftFit, topFit);
    final tr = uIsHorizontal
        ? intersect(topFit, rightFit)
        : intersect(rightFit, topFit);
    final bl =
        uIsHorizontal ? intersect(botFit, leftFit) : intersect(leftFit, botFit);
    final br = uIsHorizontal
        ? intersect(botFit, rightFit)
        : intersect(rightFit, botFit);
    if (tl == null || tr == null || bl == null || br == null) return null;

    // Validate geometry & bounds
    final double padX = imgW * 0.06;
    final double padY = imgH * 0.06;
    for (final c in [tl, tr, bl, br]) {
      if (c.dx < -padX ||
          c.dx > imgW + padX ||
          c.dy < -padY ||
          c.dy > imgH + padY) {
        return null;
      }
    }

    final double topW = (tr - tl).distance;
    final double botW = (br - bl).distance;
    final double leftH = (bl - tl).distance;
    final double rightH = (br - tr).distance;
    final double avgW = (topW + botW) / 2.0;
    final double avgH = (leftH + rightH) / 2.0;

    final double ratio = avgW / max(avgH, 1.0);
    if (ratio < 1.28 || ratio > 1.92) return null;
    if (min(topW, botW) / max(topW, botW) < 0.65) return null;
    if (min(leftH, rightH) / max(leftH, rightH) < 0.65) return null;

    double angleDeg(Offset a, Offset v, Offset b) {
      final v1 = a - v;
      final v2 = b - v;
      final den = v1.distance * v2.distance;
      if (den < 1e-3) return 0.0;
      return acos(((v1.dx * v2.dx + v1.dy * v2.dy) / den).clamp(-1.0, 1.0)) *
          180.0 /
          pi;
    }

    for (final ang in [
      angleDeg(bl, tl, tr),
      angleDeg(tl, tr, br),
      angleDeg(tr, br, bl),
      angleDeg(br, bl, tl),
    ]) {
      if (ang < 54.0 || ang > 126.0) return null;
    }

    // Verify normal boundary contrast along fitted edges (rejects false blank-wall quads)
    double edgeContrast(Offset a, Offset b, double nx, double ny) {
      double sum = 0;
      int cnt = 0;
      for (int i = 1; i <= 10; i++) {
        final t = i / 11.0;
        final ex = a.dx + (b.dx - a.dx) * t;
        final ey = a.dy + (b.dy - a.dy) * t;
        final x1 = (ex - nx * 4).round();
        final y1 = (ey - ny * 4).round();
        final x2 = (ex + nx * 4).round();
        final y2 = (ey + ny * 4).round();
        if (x1 >= 0 &&
            x1 < imgW &&
            y1 >= 0 &&
            y1 < imgH &&
            x2 >= 0 &&
            x2 < imgW &&
            y2 >= 0 &&
            y2 < imgH) {
          sum += colorDelta(image.getPixel(x1, y1), image.getPixel(x2, y2));
          cnt++;
        }
      }
      return cnt == 0 ? 0.0 : sum / cnt;
    }

    int strongEdges = 0;
    final edges = [
      edgeContrast(tl, tr, -vx, -vy),
      edgeContrast(bl, br, vx, vy),
      edgeContrast(tl, bl, -ux, -uy),
      edgeContrast(tr, br, ux, uy),
    ];
    for (final ec in edges) {
      if (ec >= 20.0) strongEdges++;
    }
    if (strongEdges < 3) return null;

    // Verify interior contains realistic card variation (not a uniform wall)
    final double quadArea = avgW * avgH;
    if (quadArea < (imgW * imgH) * 0.05) return null;

    if (requireKtpAppearance &&
        !_passesLiveKtpAppearanceCheck(
          image: image,
          tl: tl,
          tr: tr,
          br: br,
          bl: bl,
          cardBaseLuma: cardBaseLuma,
        )) {
      return null;
    }

    // Reorder corners canonically so top-edge corresponds to the edge closer to top-of-image
    final double conf =
        (0.75 + 0.05 * strongEdges - (ratio - 1.5858).abs() * 0.25)
            .clamp(0.55, 0.98);

    return (
      corners: CardCorners(
        topLeft: tl,
        topRight: tr,
        bottomRight: br,
        bottomLeft: bl,
      ),
      confidence: conf,
    );
  }

  static bool _passesLiveKtpAppearanceCheck({
    required img.Image image,
    required Offset tl,
    required Offset tr,
    required Offset br,
    required Offset bl,
    required double cardBaseLuma,
  }) {
    final int imgW = image.width;
    final int imgH = image.height;
    int total = 0;
    int inkCount = 0;
    int coolCount = 0;
    int photoCount = 0;
    double sumLuma = 0.0;
    double sumSqLuma = 0.0;

    for (int vi = 0; vi < 6; vi++) {
      final double v = 0.12 + (0.76 * vi) / 5.0;
      final Offset leftPt = Offset.lerp(tl, bl, v)!;
      final Offset rightPt = Offset.lerp(tr, br, v)!;
      for (int ui = 0; ui < 10; ui++) {
        final double u = 0.08 + (0.84 * ui) / 9.0;
        final Offset pt = Offset.lerp(leftPt, rightPt, u)!;
        final int px = pt.dx.round();
        final int py = pt.dy.round();
        if (px < 0 || px >= imgW || py < 0 || py >= imgH) continue;

        final p = image.getPixel(px, py);
        final int r = p.r.toInt();
        final int g = p.g.toInt();
        final int b = p.b.toInt();
        final double luma = 0.299 * r + 0.587 * g + 0.114 * b;

        total++;
        sumLuma += luma;
        sumSqLuma += luma * luma;

        if (luma < cardBaseLuma - 20.0) {
          inkCount++;
        }
        if (b - r >= 4 && luma >= 52.0) {
          coolCount++;
        }
        if ((r >= 115 && r - g >= 22 && r - b >= 22) ||
            (b >= 110 && b - r >= 20 && b - g >= 10)) {
          photoCount++;
        }
      }
    }

    if (total < 24) return false;
    final double mean = sumLuma / total;
    final double variance = max(0.0, (sumSqLuma / total) - (mean * mean));
    if (variance < 65.0) return false;

    final double inkFrac = inkCount / total;
    if (inkFrac < 0.02 || inkFrac > 0.68) return false;

    final double coolFrac = coolCount / total;
    return coolFrac >= 0.14 || photoCount >= 2;
  }

  static CardCorners _applySafePadding(
    CardCorners c, {
    required double imgW,
    required double imgH,
    double padFraction = 0.025,
  }) {
    final center = c.center;
    Offset padCorner(Offset pt) {
      final padded = center + (pt - center) * (1.0 + padFraction);
      return Offset(
        padded.dx.clamp(0.0, imgW - 1.0),
        padded.dy.clamp(0.0, imgH - 1.0),
      );
    }

    return CardCorners(
      topLeft: padCorner(c.topLeft),
      topRight: padCorner(c.topRight),
      bottomRight: padCorner(c.bottomRight),
      bottomLeft: padCorner(c.bottomLeft),
    );
  }

  static Future<File?> _writeTempJpg(
    img.Image image,
    String parentDir, {
    required String prefix,
  }) async {
    try {
      final encoded = img.encodeJpg(image, quality: 96);
      final outFile = File(
        '$parentDir/${prefix}_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await outFile.writeAsBytes(encoded);
      return outFile;
    } catch (_) {
      return null;
    }
  }
}
