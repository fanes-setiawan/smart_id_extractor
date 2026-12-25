import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

import '../models/smart_document_type.dart';
import 'utils.dart';

/// Intelligent document auto-cropper, perspective deskewer, and enhancer for:
/// - KTP (ID-1 aspect ratio 1.5858)
/// - SIM (ID-1 aspect ratio 1.5858, left-side photo + 4-edge perspective quad refinement)
/// - Kartu Keluarga (Landscape A4/Folio aspect ratio ~1.414)
/// - Surat Keterangan Sehat (Portrait A4 aspect ratio ~0.707)
class DocumentCropper {
  DocumentCropper._();

  /// Crops, deskews, and sharpens any document based on [SmartDocumentType].
  static Future<File?> cropDocument(
    File imageFile,
    SmartDocumentType type,
  ) async {
    try {
      final TextRecognizer recognizer = TextRecognizer();
      final InputImage inputImage = InputImage.fromFile(imageFile);
      final RecognizedText recognizedText =
          await recognizer.processImage(inputImage);
      await recognizer.close();

      return await cropDocumentWithRecognizedText(
          imageFile, type, recognizedText);
    } catch (_) {
      return null;
    }
  }

  /// Crops and rectifies [imageFile] using pre-computed [recognizedText].
  /// Supports skewed, rotated, and non-orthogonal perspective (trapezoid) documents.
  static Future<File?> cropDocumentWithRecognizedText(
    File imageFile,
    SmartDocumentType type,
    RecognizedText recognizedText,
  ) async {
    try {
      if (recognizedText.blocks.isEmpty) return null;

      final double tiltAngle = _estimateDocumentTilt(recognizedText, type);
      final double rad = tiltAngle * pi / 180.0;
      final double cosT = cos(rad);
      final double sinT = sin(rad);

      final bounds = computeDocumentUvBounds(
        recognizedText,
        type,
        cosT: cosT,
        sinT: sinT,
      );
      if (bounds == null) return null;

      Offset toXY(double u, double v) {
        return Offset(
          u * cosT - v * sinT,
          u * sinT + v * cosT,
        );
      }

      Offset tl = toXY(bounds.left, bounds.top);
      Offset tr = toXY(bounds.right, bounds.top);
      Offset bl = toXY(bounds.left, bounds.bottom);
      Offset br = toXY(bounds.right, bounds.bottom);

      var decoded = await img.decodeImageFile(imageFile.absolute.path);
      if (decoded == null) return null;
      decoded = img.bakeOrientation(decoded);

      if (type == SmartDocumentType.sim || type == SmartDocumentType.ktp) {
        final refined = refineIdCardPerspectiveQuad(
          image: decoded,
          recognizedText: recognizedText,
          estRectUv: bounds,
          cosT: cosT,
          sinT: sinT,
          type: type,
        );
        if (refined != null) {
          tl = refined.topLeft;
          tr = refined.topRight;
          bl = refined.bottomLeft;
          br = refined.bottomRight;
        }
      }

      final double rawQuadW = ((tr - tl).distance + (br - bl).distance) / 2.0;
      final int resolvedTargetWidth = type == SmartDocumentType.suratSehat
          ? 1200
          : (type == SmartDocumentType.kartuKeluarga
              ? max(decoded.width, decoded.height).clamp(1600, 2400)
              : (type == SmartDocumentType.ktp
                  ? max(rawQuadW.round(), 1400).clamp(1400, 2400)
                  : 1600));

      return await _cropDeskewAndEnhanceImage(
        sourcePath: imageFile.path,
        parentDir: imageFile.parent.path,
        image: decoded,
        tl: tl,
        tr: tr,
        bl: bl,
        br: br,
        targetWidth: resolvedTargetWidth,
        forceAspectRatio:
            (type == SmartDocumentType.sim || type == SmartDocumentType.ktp)
                ? 1.5858
                : null,
        contrastAmount: type == SmartDocumentType.ktp ? null : 108,
      );
    } catch (_) {
      return null;
    }
  }

  static double _estimateDocumentTilt(
    RecognizedText recognizedText,
    SmartDocumentType type,
  ) {
    final List<double> relevantAngles = [];
    final List<double> allAngles = [];

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        if (line.cornerPoints.length < 2) continue;
        final p0 = line.cornerPoints[0];
        final p1 = line.cornerPoints[1];
        final dx = (p1.x - p0.x).toDouble();
        final dy = (p1.y - p0.y).toDouble();
        if (dx.abs() < 20) continue;

        final a = atan2(dy, dx) * 180.0 / pi;
        if (a.abs() > 40.0) continue;

        allAngles.add(a);
        final upper = line.text.toUpperCase();
        if (type == SmartDocumentType.sim &&
            _isSimKeywordLine(upper) &&
            !_isSimExternalNoise(upper)) {
          relevantAngles.add(a);
        }
      }
    }

    final angles = relevantAngles.isNotEmpty ? relevantAngles : allAngles;
    if (angles.isEmpty) return 0.0;
    angles.sort();
    return angles[angles.length ~/ 2];
  }

  static bool _isSimExternalNoise(String upper) {
    return upper.contains('HTTP') ||
        upper.contains('HTTPS') ||
        upper.contains('WWW.') ||
        upper.contains('.COM') ||
        upper.contains('.CO.ID') ||
        upper.contains('.GO.ID') ||
        upper.contains('CARMUDI') ||
        upper.contains('SYARAT') ||
        upper.contains('PERPANJANG') ||
        upper.contains('BIAYA') ||
        upper.contains('ONLINE') ||
        upper.contains('BUKA') ||
        upper.contains('ARTIKEL') ||
        upper.contains('BERANDA') ||
        upper.contains('BOOKMARKS') ||
        (upper.contains('EDIT') && upper.contains('VIEW'));
  }

  static bool _isSimKeywordLine(String upper) {
    const kws = [
      'INDONESIA',
      'SURAT IZIN',
      'SURAT IJIN',
      'MENGEMUDI',
      'DRIVING LICENSE',
      'KEPOLISIAN',
      'KORLANTAS',
      'POLRI',
      'PRIA',
      'WANITA',
      'MALE',
      'FEMALE',
      'GOL',
      'DARAH',
      'BLOOD',
      'PEKERJAAN',
      'METRO',
      'SATPAS',
      'POLDA',
      'JABAR',
      'JATENG',
      'JATIM',
      'JAKARTA',
      'JL.',
      'JALAN',
      'BLOK',
      'BERLAKU',
      'EXPIR',
    ];
    if (kws.any((kw) => upper.contains(kw))) return true;
    if (RegExp(r'^[1-6][\.\s]').hasMatch(upper.trim())) return true;
    if (RegExp(r'\b\d{4}[-\s]?\d{4}[-\s]?\d{4,6}\b').hasMatch(upper)) {
      return true;
    }
    if (RegExp(r'\b\d{12,16}\b').hasMatch(upper)) return true;
    if (RegExp(r'\b\d{2}[-\/\.]\d{2}[-\/\.]\d{4}\b').hasMatch(upper)) {
      return true;
    }
    return RegExp(
      r'^(?:SIM\s+)?(?:A(?:\s+UMUM)?|B\s*(?:II|I|2|1)?(?:\s+UMUM)?|C\s*(?:II|I|2|1)?|D\s*(?:I|1)?)$',
    ).hasMatch(upper.trim());
  }

  /// Computes the tight rotated-frame UV document rectangle [Rect] for [type],
  /// isolating document bounds and excluding external screen/desk noise.
  static Rect? computeDocumentUvBounds(
    RecognizedText recognizedText,
    SmartDocumentType type, {
    double cosT = 1.0,
    double sinT = 0.0,
  }) {
    final projected = _projectLines(recognizedText, cosT: cosT, sinT: sinT);
    if (projected.isEmpty) return null;

    if (type == SmartDocumentType.sim) {
      final simRect = _computeSimUvBox(projected);
      if (simRect != null) return simRect;
    }

    double minU = double.infinity;
    double maxU = -double.infinity;
    double minV = double.infinity;
    double maxV = -double.infinity;

    if (type == SmartDocumentType.kartuKeluarga) {
      final kkRect = _computeKartuKeluargaUvBox(projected);
      if (kkRect != null) {
        minU = kkRect.left;
        maxU = kkRect.right;
        minV = kkRect.top;
        maxV = kkRect.bottom;
      }
    }

    if (minU >= maxU || minV >= maxV) {
      for (final item in projected) {
        if (item.minU < minU) minU = item.minU;
        if (item.maxU > maxU) maxU = item.maxU;
        if (item.minV < minV) minV = item.minV;
        if (item.maxV > maxV) maxV = item.maxV;
      }
    }

    if (minU >= maxU || minV >= maxV) return null;

    final double textW = maxU - minU;
    final double textH = maxV - minV;
    if (textW < 30 || textH < 30) return null;

    double padLeft;
    double padRight;
    double padTop;
    double padBottom;
    double targetRatio;

    switch (type) {
      case SmartDocumentType.ktp:
        targetRatio = 1.5858;
        padLeft = textW * 0.06;
        padRight = textW * 0.32;
        padTop = textH * 0.10;
        padBottom = textH * 0.12;
        break;

      case SmartDocumentType.sim:
        targetRatio = 1.5858;
        final double estH = max(textH / 0.75, textW / 1.5858);
        final double estW = estH * 1.5858;
        final double docR = maxU + estW * 0.055;
        final double docL = min(minU - estW * 0.055, docR - estW);
        final double docT = minV - estH * 0.11;
        final double docB = max(maxV + estH * 0.10, docT + estH);
        return Rect.fromLTRB(docL, docT, docR, docB);

      case SmartDocumentType.kartuKeluarga:
        targetRatio = 1.4142;
        padLeft = textW * 0.045;
        padRight = textW * 0.045;
        padTop = textH * 0.055;
        padBottom = textH * 0.055;
        break;

      case SmartDocumentType.suratSehat:
        targetRatio = 0.7071;
        padLeft = textW * 0.08;
        padRight = textW * 0.08;
        padTop = textH * 0.12;
        padBottom = textH * 0.15;
        break;
    }

    double docULeft = minU - padLeft;
    double docURight = maxU + padRight;
    double docUTop = minV - padTop;
    double docUBottom = maxV + padBottom;

    double docW = docURight - docULeft;
    double docH = docUBottom - docUTop;

    final double currentRatio = docW / docH;
    if (type == SmartDocumentType.kartuKeluarga) {
      if (currentRatio < 1.25) {
        final double neededW = docH * targetRatio;
        final double extraW = (neededW - docW) / 2.0;
        docULeft -= extraW;
        docURight += extraW;
      }
    } else if (currentRatio < targetRatio) {
      final double neededW = docH * targetRatio;
      final double extraW = (neededW - docW) / 2.0;
      docULeft -= extraW;
      docURight += extraW;
    } else {
      final double neededH = docW / targetRatio;
      final double extraH = (neededH - docH) / 2.0;
      docUTop -= extraH;
      docUBottom += extraH;
    }

    return Rect.fromLTRB(docULeft, docUTop, docURight, docUBottom);
  }

  static List<
          ({TextLine line, double minU, double maxU, double minV, double maxV})>
      _projectLines(
    RecognizedText recognizedText, {
    required double cosT,
    required double sinT,
  }) {
    final List<
        ({
          TextLine line,
          double minU,
          double maxU,
          double minV,
          double maxV
        })> projected = [];

    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        double lMinU = double.infinity;
        double lMaxU = -double.infinity;
        double lMinV = double.infinity;
        double lMaxV = -double.infinity;

        void addPt(double x, double y) {
          final double u = x * cosT + y * sinT;
          final double v = -x * sinT + y * cosT;
          if (u < lMinU) lMinU = u;
          if (u > lMaxU) lMaxU = u;
          if (v < lMinV) lMinV = v;
          if (v > lMaxV) lMaxV = v;
        }

        if (line.cornerPoints.isNotEmpty) {
          for (final p in line.cornerPoints) {
            addPt(p.x.toDouble(), p.y.toDouble());
          }
        } else {
          final r = line.boundingBox;
          addPt(r.left, r.top);
          addPt(r.right, r.top);
          addPt(r.right, r.bottom);
          addPt(r.left, r.bottom);
        }

        if (lMinU < lMaxU && lMinV < lMaxV) {
          projected.add((
            line: line,
            minU: lMinU,
            maxU: lMaxU,
            minV: lMinV,
            maxV: lMaxV,
          ));
        }
      }
    }

    return projected;
  }

  static Rect? _computeSimUvBox(
    List<({TextLine line, double minU, double maxU, double minV, double maxV})>
        projected,
  ) {
    final sortedByV = List.of(projected)
      ..sort((a, b) => a.minV.compareTo(b.minV));

    double? headerTopV;
    double headerHeight = 20.0;

    for (final item in sortedByV) {
      final upper = item.line.text.toUpperCase();
      if (_isSimExternalNoise(upper)) continue;
      if (upper.contains('SURAT IZIN MENGEMUDI') ||
          upper.contains('SURAT IJIN MENGEMUDI') ||
          upper.contains('DRIVING LICENSE') ||
          (upper == 'INDONESIA') ||
          upper.contains('KEPOLISIAN NEGARA REPUBLIK INDONESIA')) {
        headerTopV = item.minV;
        headerHeight = (item.maxV - item.minV).clamp(12.0, 80.0);
        break;
      }
    }

    double kMinU = double.infinity;
    double kMaxU = -double.infinity;
    double kMinV = double.infinity;
    double kMaxV = -double.infinity;
    int anchorCount = 0;

    final double minAllowedV = headerTopV != null
        ? headerTopV - (headerHeight * 1.5)
        : -double.infinity;

    for (final item in sortedByV) {
      if (item.minV < minAllowedV) continue;
      final upper = item.line.text.toUpperCase();
      if (_isSimExternalNoise(upper)) continue;
      if (!_isSimKeywordLine(upper)) continue;

      if (anchorCount >= 3 && kMaxU > kMinU) {
        final double currentW = kMaxU - kMinU;
        // Indonesian SIM spans ~65-90% width across text; card height cannot exceed ~0.92 * currentW
        final double maxPlausibleBottom =
            (headerTopV ?? kMinV) + max(currentW * 0.96, headerHeight * 14.0);
        if (item.minV > maxPlausibleBottom) {
          break;
        }
      }

      if (item.minU < kMinU) kMinU = item.minU;
      if (item.maxU > kMaxU) kMaxU = item.maxU;
      if (item.minV < kMinV) kMinV = item.minV;
      if (item.maxV > kMaxV) kMaxV = item.maxV;
      anchorCount++;
    }

    if (anchorCount < 2 || kMinU >= kMaxU || kMinV >= kMaxV) {
      return null;
    }

    final double anchorW = kMaxU - kMinU;
    final double hSlackLeft = anchorW * 0.16;
    final double hSlackRight = anchorW * 0.12;
    final double vTopBound =
        (headerTopV != null ? min(headerTopV, kMinV) : kMinV) -
            headerHeight * 1.2;
    final double vBottomBound = kMaxV + headerHeight * 1.6;

    double textMinU = kMinU;
    double textMaxU = kMaxU;
    double textMinV = kMinV;
    double textMaxV = kMaxV;

    for (final item in sortedByV) {
      if (item.minV < vTopBound || item.maxV > vBottomBound) continue;
      if (item.minU < kMinU - hSlackLeft || item.maxU > kMaxU + hSlackRight) {
        continue;
      }
      final upper = item.line.text.toUpperCase();
      if (_isSimExternalNoise(upper)) continue;

      if (item.minU < textMinU) textMinU = item.minU;
      if (item.maxU > textMaxU) textMaxU = item.maxU;
      if (item.minV < textMinV) textMinV = item.minV;
      if (item.maxV > textMaxV) textMaxV = item.maxV;
    }

    final double textW = textMaxU - textMinU;
    final double textH = textMaxV - textMinV;
    if (textW < 30 || textH < 20) return null;

    // On Indonesian SIM, text spans ~72-78% of card height and ~68-85% of card width,
    // with the large pasfoto sitting on the LEFT and SIM number / dates near the RIGHT (~5% margin).
    double estCardH = max(textH / 0.75, textW / 1.5858);
    double estCardW = estCardH * 1.5858;
    if (textW > estCardW * 0.88) {
      estCardW = textW * 1.12;
      estCardH = estCardW / 1.5858;
    }

    final double docURight = textMaxU + estCardW * 0.055;
    final double docULeft =
        min(textMinU - estCardW * 0.055, docURight - estCardW);
    final double docUTop = textMinV - estCardH * 0.11;
    final double docUBottom =
        max(textMaxV + estCardH * 0.095, docUTop + estCardH);

    return Rect.fromLTRB(docULeft, docUTop, docURight, docUBottom);
  }

  /// Refines an estimated rotated-frame UV rectangle [estRectUv] into a true
  /// 4-corner perspective quadrilateral `(tl, tr, br, bl)` by tracing card
  /// boundaries using luminance, color, and contrast gradients, validating that
  /// all card text stays inside the quad.
  static CardCorners? refineIdCardPerspectiveQuad({
    required img.Image image,
    required RecognizedText recognizedText,
    required Rect estRectUv,
    required double cosT,
    required double sinT,
    SmartDocumentType type = SmartDocumentType.ktp,
    List<Offset>? requiredPoints,
  }) {
    final int imgW = image.width;
    final int imgH = image.height;
    final double cardW = estRectUv.width;
    final double cardH = estRectUv.height;
    if (cardW < 80 || cardH < 50) return null;

    // Sample interior card luminance (using upper-median to avoid dark printed ink)
    final List<double> interiorLumas = [];
    for (double fv = 0.28; fv <= 0.78; fv += 0.08) {
      for (double fu = 0.25; fu <= 0.78; fu += 0.08) {
        final double u = estRectUv.left + fu * cardW;
        final double v = estRectUv.top + fv * cardH;
        final int px = (u * cosT - v * sinT).round();
        final int py = (u * sinT + v * cosT).round();
        if (px >= 0 && px < imgW && py >= 0 && py < imgH) {
          final p = image.getPixel(px, py);
          final double luma = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
          if (type == SmartDocumentType.sim) {
            if (luma >= 110 && (p.r - p.b).abs() <= 45) {
              interiorLumas.add(luma);
            }
          } else {
            // KTP plastic background spans cyan-blue to warm pale indoor tones
            if (luma >= 75 && (p.r - p.b) <= 45) {
              interiorLumas.add(luma);
            }
          }
        }
      }
    }
    if (interiorLumas.isEmpty) return null;
    interiorLumas.sort();
    final int lumaIdx = type == SmartDocumentType.ktp
        ? ((interiorLumas.length * 0.65)
            .floor()
            .clamp(0, interiorLumas.length - 1))
        : (interiorLumas.length ~/ 2);
    final double cardBaseLuma = interiorLumas[lumaIdx];

    bool isCardBodyPixel(img.Pixel p, {bool allowRedHeader = true}) {
      final int r = p.r.toInt();
      final int g = p.g.toInt();
      final int b = p.b.toInt();
      final double luma = 0.299 * r + 0.587 * g + 0.114 * b;

      if (type == SmartDocumentType.sim) {
        final bool isRedHeader = allowRedHeader &&
            r >= 120 &&
            (r - g) >= 45 &&
            (r - b) >= 45 &&
            r > g * 1.45 &&
            r > b * 1.45;
        final bool isBlueHeader = b >= 110 && (b - r) >= 22 && (b - g) >= 10;
        final bool isCoolPlastic =
            luma >= max(105.0, cardBaseLuma * 0.68) && (r - b) <= 22;
        return isRedHeader || isBlueHeader || isCoolPlastic;
      }

      // KTP: support cyan-blue plastic, bright white glare, AND warm-lit pale plastic
      final bool isCyanTint = (b - r) >= 6 && luma >= 65;
      final bool isRedPhoto = (r >= 120) && (r - g >= 25) && (r - b >= 25);
      final bool isWarmOrPalePlastic = luma >= max(85.0, cardBaseLuma * 0.65) &&
          (luma - cardBaseLuma).abs() <= 60.0 &&
          (r - b) <= 38;
      return isCyanTint || isRedPhoto || isWarmOrPalePlastic;
    }

    double colorDelta(img.Pixel a, img.Pixel b) {
      return (a.r - b.r).abs().toDouble() +
          (a.g - b.g).abs().toDouble() +
          (a.b - b.b).abs().toDouble();
    }

    Offset uvToXy(double u, double v) =>
        Offset(u * cosT - v * sinT, u * sinT + v * cosT);

    final List<Offset> mustContainPoints =
        requiredPoints != null ? List<Offset>.from(requiredPoints) : <Offset>[];
    if (requiredPoints == null) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final upper = line.text.toUpperCase();
          if (type == SmartDocumentType.sim && _isSimExternalNoise(upper)) {
            continue;
          }
          final double lcU = line.boundingBox.center.dx * cosT +
              line.boundingBox.center.dy * sinT;
          final double lcV = -line.boundingBox.center.dx * sinT +
              line.boundingBox.center.dy * cosT;
          if (lcU >= estRectUv.left &&
              lcU <= estRectUv.right &&
              lcV >= estRectUv.top &&
              lcV <= estRectUv.bottom) {
            mustContainPoints.add(line.boundingBox.topLeft);
            mustContainPoints.add(line.boundingBox.bottomRight);
          }
        }
      }
    }

    const int numSamples = 29;
    final double ux = cosT;
    final double uy = sinT;
    final double vx = -sinT;
    final double vy = cosT;
    final double cx =
        (estRectUv.center.dx) * cosT - (estRectUv.center.dy) * sinT;
    final double cy =
        (estRectUv.center.dx) * sinT + (estRectUv.center.dy) * cosT;

    List<Offset> scanEdge({
      required bool horizontalEdge,
      required double sign,
    }) {
      final pts = <Offset>[];
      final double span = horizontalEdge ? cardW * 0.78 : cardH * 0.72;
      final double halfSpan = span / 2.0;
      final double dim = horizontalEdge ? cardH : cardW;
      final int startOffset = (dim * 0.20).round();
      final int endOffset = (dim * 0.16).round();
      final int totalSteps = startOffset + endOffset;

      for (int i = 0; i < numSamples; i++) {
        final double along = -halfSpan + (span * i) / (numSamples - 1);
        final double edgeBaseX = horizontalEdge
            ? cx + along * ux + sign * (cardH / 2.0) * vx
            : cx + sign * (cardW / 2.0) * ux + along * vx;
        final double edgeBaseY = horizontalEdge
            ? cy + along * uy + sign * (cardH / 2.0) * vy
            : cy + sign * (cardW / 2.0) * uy + along * vy;

        final double inX = horizontalEdge ? -sign * vx : -sign * ux;
        final double inY = horizontalEdge ? -sign * vy : -sign * uy;

        final double sx = edgeBaseX - startOffset * inX;
        final double sy = edgeBaseY - startOffset * inY;

        for (int step = 2; step < totalSteps - 3; step++) {
          final int rx = (sx + step * inX).round();
          final int ry = (sy + step * inY).round();
          final int prevX = (sx + (step - 2) * inX).round();
          final int prevY = (sy + (step - 2) * inY).round();
          final int nx1 = (sx + (step + 1) * inX).round();
          final int ny1 = (sy + (step + 1) * inY).round();
          final int nx2 = (sx + (step + 2) * inX).round();
          final int ny2 = (sy + (step + 2) * inY).round();

          if (rx < 0 ||
              rx >= imgW ||
              ry < 0 ||
              ry >= imgH ||
              prevX < 0 ||
              prevX >= imgW ||
              prevY < 0 ||
              prevY >= imgH ||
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

          final pPrev = image.getPixel(prevX, prevY);
          final pCur = image.getPixel(rx, ry);
          final p1 = image.getPixel(nx1, ny1);
          final p2 = image.getPixel(nx2, ny2);

          final bool allowRed = type == SmartDocumentType.sim
              ? (horizontalEdge && sign < 0)
              : false;
          final bool insideNow =
              isCardBodyPixel(pCur, allowRedHeader: allowRed) &&
                  isCardBodyPixel(p1, allowRedHeader: allowRed) &&
                  isCardBodyPixel(p2, allowRedHeader: allowRed);
          if (!insideNow) continue;

          final bool outsideBefore =
              !isCardBodyPixel(pPrev, allowRedHeader: allowRed);
          final bool sharpBoundary = colorDelta(pCur, pPrev) >= 42.0;

          if (outsideBefore || sharpBoundary) {
            pts.add(Offset(rx.toDouble(), ry.toDouble()));
            break;
          }
        }
      }
      return pts;
    }

    final topPts = scanEdge(horizontalEdge: true, sign: -1.0);
    final botPts = scanEdge(horizontalEdge: true, sign: 1.0);
    final leftPts = scanEdge(horizontalEdge: false, sign: -1.0);
    final rightPts = scanEdge(horizontalEdge: false, sign: 1.0);

    if (topPts.length < 8 ||
        botPts.length < 8 ||
        leftPts.length < 8 ||
        rightPts.length < 8) {
      return null;
    }

    final topFit = fitRobustLine(topPts, vertical: false);
    final botFit = fitRobustLine(botPts, vertical: false);
    final leftFit = fitRobustLine(leftPts, vertical: true);
    final rightFit = fitRobustLine(rightPts, vertical: true);

    if (topFit == null ||
        botFit == null ||
        leftFit == null ||
        rightFit == null) {
      return null;
    }

    Offset? intersect(
      MapEntry<double, double> horiz,
      MapEntry<double, double> vert,
    ) {
      final double denom = 1.0 - horiz.key * vert.key;
      if (denom.abs() < 0.05) return null;
      final double y = (horiz.key * vert.value + horiz.value) / denom;
      final double x = vert.key * y + vert.value;
      return Offset(x, y);
    }

    final tl = intersect(topFit, leftFit);
    final tr = intersect(topFit, rightFit);
    final bl = intersect(botFit, leftFit);
    final br = intersect(botFit, rightFit);
    if (tl == null || tr == null || bl == null || br == null) return null;

    // Validate quad stays within sane image bounds
    final double boundPadX = imgW * 0.06;
    final double boundPadY = imgH * 0.06;
    for (final c in [tl, tr, bl, br]) {
      if (c.dx < -boundPadX ||
          c.dx > imgW + boundPadX ||
          c.dy < -boundPadY ||
          c.dy > imgH + boundPadY) {
        return null;
      }
    }

    final double topW = (tr - tl).distance;
    final double botW = (br - bl).distance;
    final double leftH = (bl - tl).distance;
    final double rightH = (br - tr).distance;
    final double avgW = (topW + botW) / 2.0;
    final double avgH = (leftH + rightH) / 2.0;

    if (topW < cardW * 0.55 ||
        topW > cardW * 1.45 ||
        botW < cardW * 0.55 ||
        botW > cardW * 1.45 ||
        leftH < cardH * 0.55 ||
        leftH > cardH * 1.45 ||
        rightH < cardH * 0.55 ||
        rightH > cardH * 1.45) {
      return null;
    }

    final double quadRatio = avgW / max(avgH, 1.0);
    if (quadRatio < 1.25 || quadRatio > 2.00) {
      return null;
    }

    double cornerAngleDeg(Offset a, Offset vertex, Offset b) {
      final v1 = a - vertex;
      final v2 = b - vertex;
      final denom = v1.distance * v2.distance;
      if (denom < 1e-3) return 0.0;
      final cosA = ((v1.dx * v2.dx + v1.dy * v2.dy) / denom).clamp(-1.0, 1.0);
      return acos(cosA) * 180.0 / pi;
    }

    for (final ang in [
      cornerAngleDeg(bl, tl, tr),
      cornerAngleDeg(tl, tr, br),
      cornerAngleDeg(tr, br, bl),
      cornerAngleDeg(br, bl, tl),
    ]) {
      if (ang < 50.0 || ang > 130.0) return null;
    }

    bool pointInsideQuad(Offset p) {
      double cross(Offset a, Offset b, Offset pt) =>
          (b.dx - a.dx) * (pt.dy - a.dy) - (b.dy - a.dy) * (pt.dx - a.dx);
      final c1 = cross(tl, tr, p);
      final c2 = cross(tr, br, p);
      final c3 = cross(br, bl, p);
      final c4 = cross(bl, tl, p);
      final bool allNonNeg = c1 >= -4 && c2 >= -4 && c3 >= -4 && c4 >= -4;
      final bool allNonPos = c1 <= 4 && c2 <= 4 && c3 <= 4 && c4 <= 4;
      return allNonNeg || allNonPos;
    }

    for (final pt in mustContainPoints) {
      if (!pointInsideQuad(pt)) {
        return null;
      }
    }

    final fallbackTl = uvToXy(estRectUv.left, estRectUv.top);
    if ((tl - fallbackTl).distance > cardW * 0.45) {
      return null;
    }

    return CardCorners(
      topLeft: tl,
      topRight: tr,
      bottomLeft: bl,
      bottomRight: br,
    );
  }

  static Rect? _computeKartuKeluargaUvBox(
    List<({TextLine line, double minU, double maxU, double minV, double maxV})>
        projected,
  ) {
    bool isExternalUiNoise(String upper) {
      return upper.contains('HTTP') ||
          upper.contains('HTTPS') ||
          upper.contains('WWW.') ||
          upper.contains('.GO.ID') ||
          upper.contains('.COM') ||
          upper.contains('APA ITU') ||
          upper.contains('BERANDA') ||
          upper.contains('BOOKMARKS') ||
          (upper.contains('EDIT') && upper.contains('VIEW'));
    }

    const kkKeywords = [
      'KARTU KELUARGA',
      'KEPALA KELUARGA',
      'ALAMAT',
      'RT/RW',
      'DESA/KELURAHAN',
      'KELURAHAN',
      'KECAMATAN',
      'KABUPATEN',
      'KOTA',
      'PROVINSI',
      'KODE POS',
      'NAMA LENGKAP',
      'NIK',
      'JENIS KELAMIN',
      'TEMPAT LAHIR',
      'TANGGAL LAHIR',
      'AGAMA',
      'PENDIDIKAN',
      'PEKERJAAN',
      'STATUS PERKAWINAN',
      'HUBUNGAN DALAM KELUARGA',
      'KEWARGANEGARAAN',
      'NO. PASPOR',
      'NAMA ORANG TUA',
      'DIKELUARKAN TANGGAL',
      'KEPALA DINAS',
      'DISDUKCAPIL',
    ];

    double? headerTopV;
    double headerHeight = 20.0;

    final sortedByV = List.of(projected)
      ..sort((a, b) => a.minV.compareTo(b.minV));

    for (final item in sortedByV) {
      final upper = item.line.text.toUpperCase();
      if (isExternalUiNoise(upper)) continue;
      if (upper.contains('KARTU KELUARGA') && !upper.contains('(KK)')) {
        headerTopV = item.minV;
        headerHeight = (item.maxV - item.minV).clamp(12.0, 80.0);
        break;
      }
    }

    if (headerTopV == null) {
      for (final item in sortedByV) {
        final upper = item.line.text.toUpperCase();
        if (isExternalUiNoise(upper)) continue;
        if (upper.contains('KARTU KELUARGA')) {
          headerTopV = item.minV;
          headerHeight = (item.maxV - item.minV).clamp(12.0, 80.0);
          break;
        }
      }
    }

    double kMinU = double.infinity;
    double kMaxU = -double.infinity;
    double kMinV = double.infinity;
    double kMaxV = -double.infinity;
    int anchorCount = 0;

    final double minAllowedV = headerTopV != null
        ? headerTopV - (headerHeight * 1.4)
        : -double.infinity;

    for (final item in sortedByV) {
      if (item.minV < minAllowedV) continue;
      final upper = item.line.text.toUpperCase();
      if (isExternalUiNoise(upper)) continue;

      final bool isKeywordLine = kkKeywords.any((kw) => upper.contains(kw)) ||
          RegExp(r'\b\d{16}\b').hasMatch(upper.replaceAll(' ', ''));
      if (!isKeywordLine) continue;

      if (anchorCount >= 3 && kMaxU > kMinU) {
        final double currentW = kMaxU - kMinU;
        final double maxPlausibleBottom =
            (headerTopV ?? kMinV) + currentW * 0.95;
        if (item.minV > maxPlausibleBottom) {
          break;
        }
      }

      if (item.minU < kMinU) kMinU = item.minU;
      if (item.maxU > kMaxU) kMaxU = item.maxU;
      if (item.minV < kMinV) kMinV = item.minV;
      if (item.maxV > kMaxV) kMaxV = item.maxV;
      anchorCount++;
    }

    if (anchorCount < 3 || kMinU >= kMaxU || kMinV >= kMaxV) {
      return null;
    }

    final double anchorW = kMaxU - kMinU;
    final double hSlack = anchorW * 0.08;
    final double vTopBound =
        (headerTopV != null ? min(headerTopV, kMinV) : kMinV) -
            headerHeight * 1.2;
    final double vBottomBound = kMaxV + headerHeight * 1.5;

    double finalMinU = kMinU;
    double finalMaxU = kMaxU;
    double finalMinV = kMinV;
    double finalMaxV = kMaxV;

    for (final item in sortedByV) {
      if (item.minV < vTopBound || item.maxV > vBottomBound) continue;
      if (item.minU < kMinU - hSlack || item.maxU > kMaxU + hSlack) continue;
      final upper = item.line.text.toUpperCase();
      if (isExternalUiNoise(upper)) continue;

      if (item.minU < finalMinU) finalMinU = item.minU;
      if (item.maxU > finalMaxU) finalMaxU = item.maxU;
      if (item.minV < finalMinV) finalMinV = item.minV;
      if (item.maxV > finalMaxV) finalMaxV = item.maxV;
    }

    if (finalMinU >= finalMaxU || finalMinV >= finalMaxV) return null;
    return Rect.fromLTRB(finalMinU, finalMinV, finalMaxU, finalMaxV);
  }

  /// Rectifies an already-decoded upright [image] using 4 corner points `(tl, tr, bl, br)`
  /// without unnecessary downscaling, keeping small identity text sharp.
  static Future<File?> rectifyCardQuad({
    required img.Image image,
    required String parentDir,
    required CardCorners corners,
    int? targetWidth,
    double forceAspectRatio = 1.5858,
    num? contrastAmount,
    String filePrefix = 'ktp_crop',
  }) async {
    final double rawDocW = ((corners.topRight - corners.topLeft).distance +
            (corners.bottomRight - corners.bottomLeft).distance) /
        2.0;
    final int resolvedW =
        targetWidth ?? max(rawDocW.round(), 1400).clamp(1400, 2400);
    return _cropDeskewAndEnhanceImage(
      sourcePath: '',
      parentDir: parentDir,
      image: image,
      tl: corners.topLeft,
      tr: corners.topRight,
      bl: corners.bottomLeft,
      br: corners.bottomRight,
      targetWidth: resolvedW,
      forceAspectRatio: forceAspectRatio,
      contrastAmount: contrastAmount,
      filePrefix: filePrefix,
    );
  }

  static Future<File?> _cropDeskewAndEnhanceImage({
    required String sourcePath,
    required String parentDir,
    required img.Image image,
    required Offset tl,
    required Offset tr,
    required Offset bl,
    required Offset br,
    required int targetWidth,
    double? forceAspectRatio,
    num? contrastAmount = 108,
    String filePrefix = 'doc_enhanced',
  }) async {
    final int imgW = image.width;
    final int imgH = image.height;

    final double rawDocW = ((tr - tl).distance + (br - bl).distance) / 2.0;
    final double rawDocH = ((bl - tl).distance + (br - tr).distance) / 2.0;
    final double actualRatio = forceAspectRatio ??
        ((rawDocW > 1 && rawDocH > 1) ? (rawDocW / rawDocH) : 1.4142);

    int cx(double v) => v.round().clamp(0, imgW - 1);
    int cy(double v) => v.round().clamp(0, imgH - 1);

    final int outW = targetWidth;
    final int outH = (targetWidth / actualRatio).round().clamp(100, 4000);

    final rectified = img.copyRectify(
      image,
      topLeft: img.Point(cx(tl.dx), cy(tl.dy)),
      topRight: img.Point(cx(tr.dx), cy(tr.dy)),
      bottomLeft: img.Point(cx(bl.dx), cy(bl.dy)),
      bottomRight: img.Point(cx(br.dx), cy(br.dy)),
      toImage: img.Image(width: outW, height: outH),
      interpolation: img.Interpolation.linear,
    );

    img.Image enhanced = rectified;
    if (contrastAmount != null) {
      try {
        enhanced = img.contrast(enhanced, contrast: contrastAmount);
      } catch (_) {
        enhanced = rectified;
      }
    }

    final List<int> encoded = img.encodeJpg(enhanced, quality: 96);
    final String outputPath =
        '$parentDir/${filePrefix}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final File resultFile = File(outputPath);
    await resultFile.writeAsBytes(encoded);
    return resultFile;
  }

  /// Creates a high-contrast grayscale OCR-optimized temporary copy of [imageFile]
  /// (upscaled if width < 2200px) to help MLKit read small/faded KK table digits cleanly.
  static Future<File?> createEnhancedOcrCopy(File imageFile) async {
    try {
      var decoded = await img.decodeImageFile(imageFile.absolute.path);
      if (decoded == null) return null;
      decoded = img.bakeOrientation(decoded);

      if (decoded.width < 2200) {
        decoded = img.copyResize(
          decoded,
          width: 2200,
          interpolation: img.Interpolation.cubic,
        );
      }

      decoded = img.grayscale(decoded);
      decoded = img.contrast(decoded, contrast: 135);

      final encoded = img.encodeJpg(decoded, quality: 95);
      final outFile = File(
        '${Directory.systemTemp.path}/kk_ocr_enh_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await outFile.writeAsBytes(encoded);
      return outFile;
    } catch (_) {
      return null;
    }
  }

  /// Extracts zoomed-in sub-crops of the Kartu Keluarga family-members table
  /// (`Nama Lengkap` + `NIK` column) upscaled for MLKit's native resolution so
  /// tiny 5-9px digits inside dense A4 tables become crisp 25-50px characters.
  static Future<List<File>> createZoomedKkTableBands(File imageFile) async {
    return _generateZoomedBands(
      imageFile,
      prefix: 'kk_band',
      minWidth: 200,
      minHeight: 150,
      bands: const [
        // Band 1: Nama Lengkap + NIK combined (left half, upper table rows 1..10)
        (
          x: 0.00,
          y: 0.16,
          bw: 0.48,
          bh: 0.44,
          targetW: 1800,
          grayscaleContrast: false,
          contrast: 118,
          tag: 'nama_nik',
        ),
        // Band 2: Tight zoom on NIK column (color enhanced, preserves thin strokes)
        (
          x: 0.16,
          y: 0.19,
          bw: 0.27,
          bh: 0.39,
          targetW: 1500,
          grayscaleContrast: false,
          contrast: 118,
          tag: 'nik_col_color',
        ),
        // Band 3: Tight zoom on NIK column (grayscale + boosted contrast for faint ink)
        (
          x: 0.16,
          y: 0.19,
          bw: 0.27,
          bh: 0.39,
          targetW: 1500,
          grayscaleContrast: true,
          contrast: 132,
          tag: 'nik_col_gray',
        ),
      ],
    );
  }

  /// Extracts zoomed-in horizontal & text-column bands from a landscape ID-1 KTP
  /// card image so small fields (Nama, TTL, Alamat, RT/RW, Kel/Desa, Kecamatan,
  /// Pekerjaan, etc.) become crisp high-resolution text without right-side glare.
  /// Creates zoomed, contrast-boosted crops of key KTP text bands (`text_col`,
  /// `upper`, `lower`, `gray_enh`). When [onlyTags] is provided, generates only
  /// those requested bands to avoid unnecessary image encoding and OCR overhead.
  static Future<List<File>> createZoomedKtpBands(
    File imageFile, {
    List<String>? onlyTags,
  }) async {
    const allBands = [
      // Band 1: Full left text column (removes right photo/hologram glare)
      (
        x: 0.00,
        y: 0.00,
        bw: 0.76,
        bh: 1.00,
        targetW: 1800,
        grayscaleContrast: false,
        contrast: 118,
        tag: 'text_col',
      ),
      // Band 2: Upper header, NIK, Nama, Tempat/Tgl Lahir, Jenis Kelamin
      (
        x: 0.00,
        y: 0.00,
        bw: 0.76,
        bh: 0.56,
        targetW: 1800,
        grayscaleContrast: false,
        contrast: 122,
        tag: 'upper',
      ),
      // Band 3: Alamat, RT/RW, Kel/Desa, Kecamatan, Agama, Status, Pekerjaan, WNI
      (
        x: 0.00,
        y: 0.36,
        bw: 0.76,
        bh: 0.64,
        targetW: 1800,
        grayscaleContrast: false,
        contrast: 124,
        tag: 'lower',
      ),
      // Band 4: High-contrast grayscale rescue for faded or low-light e-KTP ink
      (
        x: 0.00,
        y: 0.00,
        bw: 0.76,
        bh: 1.00,
        targetW: 1900,
        grayscaleContrast: true,
        contrast: 132,
        tag: 'gray_enh',
      ),
    ];

    final selectedBands = (onlyTags == null || onlyTags.isEmpty)
        ? allBands
        : onlyTags
            .map((t) => allBands.where((b) => b.tag == t).firstOrNull)
            .whereType<
                ({
                  double x,
                  double y,
                  double bw,
                  double bh,
                  int targetW,
                  bool grayscaleContrast,
                  num contrast,
                  String tag,
                })>()
            .toList();
    if (selectedBands.isEmpty) return const [];

    return _generateZoomedBands(
      imageFile,
      prefix: 'ktp_band',
      minWidth: 200,
      minHeight: 120,
      requireLandscapeCard: true,
      bands: selectedBands,
    );
  }

  static Future<List<File>> _generateZoomedBands(
    File imageFile, {
    required String prefix,
    required int minWidth,
    required int minHeight,
    bool requireLandscapeCard = false,
    required List<
            ({
              double x,
              double y,
              double bw,
              double bh,
              int targetW,
              bool grayscaleContrast,
              num contrast,
              String tag,
            })>
        bands,
  }) async {
    final List<File> outFiles = [];
    try {
      var decoded = await img.decodeImageFile(imageFile.absolute.path);
      if (decoded == null) return outFiles;
      decoded = img.bakeOrientation(decoded);

      final int w = decoded.width;
      final int h = decoded.height;
      if (w < minWidth || h < minHeight) return outFiles;
      if (requireLandscapeCard && w < h * 1.15) return outFiles;

      final stamp = DateTime.now().microsecondsSinceEpoch;
      for (final b in bands) {
        final int cropX = (w * b.x).round().clamp(0, w - 2);
        final int cropY = (h * b.y).round().clamp(0, h - 2);
        final int cropW = (w * b.bw).round().clamp(2, w - cropX);
        final int cropH = (h * b.bh).round().clamp(2, h - cropY);

        var slice = img.copyCrop(
          decoded,
          x: cropX,
          y: cropY,
          width: cropW,
          height: cropH,
        );

        slice = img.copyResize(
          slice,
          width: b.targetW,
          interpolation: img.Interpolation.cubic,
        );

        if (b.grayscaleContrast) {
          slice = img.grayscale(slice);
        }
        slice = img.contrast(slice, contrast: b.contrast);

        final encoded = img.encodeJpg(slice, quality: 96);
        final f =
            File('${Directory.systemTemp.path}/${prefix}_${b.tag}_$stamp.jpg');
        await f.writeAsBytes(encoded);
        outFiles.add(f);
      }
      return outFiles;
    } catch (_) {
      return outFiles;
    }
  }

  /// Creates a rotated copy of [imageFile] by [angleDegrees] (e.g. 90 or 270)
  /// so sideways gallery/portrait captures can be scanned upright.
  static Future<File?> createRotatedCopy(
    File imageFile,
    int angleDegrees,
  ) async {
    try {
      var decoded = await img.decodeImageFile(imageFile.absolute.path);
      if (decoded == null) return null;
      decoded = img.bakeOrientation(decoded);
      final rotated = img.copyRotate(decoded, angle: angleDegrees);
      final encoded = img.encodeJpg(rotated, quality: 95);
      final outFile = File(
        '${Directory.systemTemp.path}/kk_rot_${angleDegrees}_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await outFile.writeAsBytes(encoded);
      return outFile;
    } catch (_) {
      return null;
    }
  }
}
