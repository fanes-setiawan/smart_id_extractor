import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/ktp_visual_detector.dart';

Offset _mapCardPt(
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl,
  double u,
  double v,
) {
  final top = Offset.lerp(tl, tr, u)!;
  final bot = Offset.lerp(bl, br, u)!;
  return Offset.lerp(top, bot, v)!;
}

void _fillQuad(
  img.Image canvas,
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl,
  img.ColorRgb8 color,
) {
  final minX = [tl.dx, tr.dx, br.dx, bl.dx]
      .reduce(min)
      .floor()
      .clamp(0, canvas.width - 1);
  final maxX = [tl.dx, tr.dx, br.dx, bl.dx]
      .reduce(max)
      .ceil()
      .clamp(0, canvas.width - 1);
  final minY = [tl.dy, tr.dy, br.dy, bl.dy]
      .reduce(min)
      .floor()
      .clamp(0, canvas.height - 1);
  final maxY = [tl.dy, tr.dy, br.dy, bl.dy]
      .reduce(max)
      .ceil()
      .clamp(0, canvas.height - 1);

  double cross(Offset a, Offset b, Offset p) =>
      (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);

  for (int y = minY; y <= maxY; y++) {
    for (int x = minX; x <= maxX; x++) {
      final p = Offset(x.toDouble(), y.toDouble());
      final c1 = cross(tl, tr, p);
      final c2 = cross(tr, br, p);
      final c3 = cross(br, bl, p);
      final c4 = cross(bl, tl, p);
      if ((c1 >= 0 && c2 >= 0 && c3 >= 0 && c4 >= 0) ||
          (c1 <= 0 && c2 <= 0 && c3 <= 0 && c4 <= 0)) {
        canvas.setPixel(x, y, color);
      }
    }
  }
}

TextLine _quadTextLine(
  String text,
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl,
  double u1,
  double v1,
  double u2,
  double v2,
) {
  final p0 = _mapCardPt(tl, tr, br, bl, u1, v1);
  final p1 = _mapCardPt(tl, tr, br, bl, u2, v1);
  final p2 = _mapCardPt(tl, tr, br, bl, u2, v2);
  final p3 = _mapCardPt(tl, tr, br, bl, u1, v2);
  final left = [p0.dx, p1.dx, p2.dx, p3.dx].reduce(min);
  final right = [p0.dx, p1.dx, p2.dx, p3.dx].reduce(max);
  final top = [p0.dy, p1.dy, p2.dy, p3.dy].reduce(min);
  final bottom = [p0.dy, p1.dy, p2.dy, p3.dy].reduce(max);
  return TextLine(
    text: text,
    elements: const [],
    boundingBox: Rect.fromLTRB(left, top, right, bottom),
    recognizedLanguages: const ['id'],
    cornerPoints: [
      Point<int>(p0.dx.round(), p0.dy.round()),
      Point<int>(p1.dx.round(), p1.dy.round()),
      Point<int>(p2.dx.round(), p2.dy.round()),
      Point<int>(p3.dx.round(), p3.dy.round()),
    ],
    confidence: 0.9,
    angle: 0.0,
  );
}

RecognizedText _recognizedFromLines(List<TextLine> lines, Size imgSize) {
  final fullText = lines.map((l) => l.text).join('\n');
  final blocks = lines
      .map(
        (l) => TextBlock(
          text: l.text,
          lines: [l],
          boundingBox: l.boundingBox,
          recognizedLanguages: const ['id'],
          cornerPoints: l.cornerPoints,
        ),
      )
      .toList();
  return RecognizedText(text: fullText, blocks: blocks);
}

void main() {
  group('Unified KTP Preprocessing & Crop Pipeline Tests', () {
    test(
        'Rectifies tilted warm-lit full camera KTP even when bottom footer missed on first pass',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_pipe_full_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      // Warm brownish-dark desk background (non-blue)
      final canvas = img.Image(width: 1600, height: 1200);
      img.fill(canvas, color: img.ColorRgb8(72, 54, 42));

      // Tilted warm-lit KTP trapezoid inside full camera frame (b - r close to 0)
      const tl = Offset(300, 260);
      const tr = Offset(1220, 320);
      const br = Offset(1280, 900);
      const bl = Offset(260, 810);

      // Warm indoor KTP card tone (luma high, b-r small so old blue-only detector failed)
      _fillQuad(canvas, tl, tr, br, bl, img.ColorRgb8(206, 212, 214));

      final inputFile = File('${tmpDir.path}/camera_full.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      // Initial OCR only caught header + middle lines (missed bottom Berlaku Hingga)
      final lines = [
        _quadTextLine(
            'PROVINSI JAWA TENGAH', tl, tr, br, bl, 0.18, 0.05, 0.80, 0.11),
        _quadTextLine(
            'KABUPATEN PEKALONGAN', tl, tr, br, bl, 0.20, 0.11, 0.78, 0.16),
        _quadTextLine('NIK', tl, tr, br, bl, 0.05, 0.21, 0.14, 0.27),
        _quadTextLine(
            '3326091003780012', tl, tr, br, bl, 0.24, 0.21, 0.62, 0.27),
        _quadTextLine(
            'Nama : AMAT FAOZI', tl, tr, br, bl, 0.05, 0.30, 0.56, 0.35),
        _quadTextLine(
            'Alamat : DUSUN KAUMAN', tl, tr, br, bl, 0.05, 0.48, 0.58, 0.54),
      ];
      final recognized = _recognizedFromLines(lines, const Size(1600, 1200));

      final croppedFile = await KtpExtractor.cropImageForKtpWithRecognizedText(
        inputFile,
        recognized,
      );

      expect(croppedFile, isNotNull);
      final outImg = img.decodeImage(await croppedFile!.readAsBytes())!;
      expect(outImg.width, greaterThanOrEqualTo(1400));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.05));

      // Bottom-left & bottom-right corners of rectified image must be card plastic (not dark desk!)
      final botLeft = outImg.getPixel(
          (outImg.width * 0.08).round(), (outImg.height * 0.90).round());
      final topCenter = outImg.getPixel(
          (outImg.width * 0.50).round(), (outImg.height * 0.08).round());
      expect(botLeft.r, greaterThan(160));
      expect(topCenter.r, greaterThan(160));
    });

    test(
        'Normalizes 90-degree rotated portrait KTP into upright landscape ID-1 card',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_pipe_rot90_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1000, height: 1500);
      img.fill(canvas, color: img.ColorRgb8(40, 44, 52));

      // KTP oriented vertically (rotated +90 deg clockwise: top edge is on the right)
      // tl(card) = (780, 220), tr(card) = (780, 1220), br(card) = (150, 1220), bl(card) = (150, 220)
      const tl = Offset(780, 220);
      const tr = Offset(780, 1220);
      const br = Offset(150, 1220);
      const bl = Offset(150, 220);

      _fillQuad(canvas, tl, tr, br, bl, img.ColorRgb8(190, 222, 240));
      final inputFile = File('${tmpDir.path}/portrait_rot90.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final lines = [
        _quadTextLine(
            'PROVINSI JAWA BARAT', tl, tr, br, bl, 0.16, 0.05, 0.84, 0.11),
        _quadTextLine(
            'NIK : 3201011005920001', tl, tr, br, bl, 0.06, 0.21, 0.65, 0.27),
        _quadTextLine(
            'Nama : PUTRA PRATAMA', tl, tr, br, bl, 0.06, 0.31, 0.60, 0.36),
        _quadTextLine(
            'Alamat : JL. MERDEKA', tl, tr, br, bl, 0.06, 0.48, 0.62, 0.54),
        _quadTextLine('Berlaku Hingga : SEUMUR HIDUP', tl, tr, br, bl, 0.06,
            0.82, 0.66, 0.88),
      ];
      final recognized = _recognizedFromLines(lines, const Size(1000, 1500));

      final croppedFile = await KtpExtractor.cropImageForKtpWithRecognizedText(
        inputFile,
        recognized,
      );

      expect(croppedFile, isNotNull);
      final outImg = img.decodeImage(await croppedFile!.readAsBytes())!;
      // Rectified output MUST be landscape (~1.5858)
      expect(outImg.width, greaterThan(outImg.height));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.05));
    });

    test(
        'Skips destructive re-crop when gallery KTP is already tightly cropped and upright',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_pipe_tight_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1400, height: 883);
      img.fill(canvas, color: img.ColorRgb8(195, 224, 240));
      final inputFile = File('${tmpDir.path}/tight_gallery.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      const tl = Offset(0, 0);
      const tr = Offset(1400, 0);
      const br = Offset(1400, 883);
      const bl = Offset(0, 883);

      final lines = [
        _quadTextLine(
            'PROVINSI DKI JAKARTA', tl, tr, br, bl, 0.16, 0.05, 0.84, 0.11),
        _quadTextLine(
            'NIK : 3171011708900001', tl, tr, br, bl, 0.05, 0.21, 0.64, 0.27),
        _quadTextLine(
            'Nama : BUDI SANTOSO', tl, tr, br, bl, 0.05, 0.30, 0.56, 0.35),
        _quadTextLine('Alamat : JL. SUDIRMAN NO 1', tl, tr, br, bl, 0.05, 0.48,
            0.62, 0.54),
        _quadTextLine('Berlaku Hingga : SEUMUR HIDUP', tl, tr, br, bl, 0.05,
            0.83, 0.64, 0.89),
      ];
      final recognized = _recognizedFromLines(lines, const Size(1400, 883));

      final croppedFile = await KtpExtractor.cropImageForKtpWithRecognizedText(
        inputFile,
        recognized,
      );

      // Returns null -> caller keeps originalFile untouched without lossy re-encoding
      expect(croppedFile, isNull);
    });

    test('Never forces a KTP crop on non-KTP documents', () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_pipe_nonktp_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1000, height: 800);
      img.fill(canvas, color: img.ColorRgb8(240, 240, 240));
      final inputFile = File('${tmpDir.path}/receipt.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 90));

      final recognized = _recognizedFromLines(
        [
          TextLine(
            text: 'STRUK BELANJA MINIMARKET',
            elements: const [],
            boundingBox: const Rect.fromLTWH(100, 100, 500, 40),
            recognizedLanguages: const ['id'],
            cornerPoints: const [
              Point<int>(100, 100),
              Point<int>(600, 100),
              Point<int>(600, 140),
              Point<int>(100, 140),
            ],
            confidence: 0.9,
            angle: 0.0,
          ),
        ],
        const Size(1000, 800),
      );

      final croppedFile = await KtpExtractor.cropImageForKtpWithRecognizedText(
        inputFile,
        recognized,
      );
      expect(croppedFile, isNull);
    });
  });

  group('OCR-Free DETECT -> CROP & Orientation Correction (0/90/180/270)', () {
    void fillCardRegion(
      img.Image canvas,
      Offset tl,
      Offset tr,
      Offset br,
      Offset bl,
      double u1,
      double v1,
      double u2,
      double v2,
      img.ColorRgb8 color,
    ) {
      _fillQuad(
        canvas,
        _mapCardPt(tl, tr, br, bl, u1, v1),
        _mapCardPt(tl, tr, br, bl, u2, v1),
        _mapCardPt(tl, tr, br, bl, u2, v2),
        _mapCardPt(tl, tr, br, bl, u1, v2),
        color,
      );
    }

    void drawSyntheticKtpOnCanvas(
      img.Image canvas,
      Offset tl,
      Offset tr,
      Offset br,
      Offset bl, {
      img.ColorRgb8? cardColor,
      img.ColorRgb8? pasfotoColor,
    }) {
      // KTP plastic surface (light cyan-blue)
      _fillQuad(
        canvas,
        tl,
        tr,
        br,
        bl,
        cardColor ?? img.ColorRgb8(186, 224, 244),
      );
      // Pasfoto box on card's right side (u: 0.72..0.94, v: 0.22..0.68)
      fillCardRegion(
        canvas,
        tl,
        tr,
        br,
        bl,
        0.72,
        0.22,
        0.94,
        0.68,
        pasfotoColor ?? img.ColorRgb8(210, 42, 48),
      );
      // Dark header & text bars for PROVINSI, NIK, Nama, Alamat
      for (final rect in [
        [0.18, 0.06, 0.82, 0.11],
        [0.20, 0.12, 0.78, 0.16],
        [0.06, 0.22, 0.62, 0.28],
        [0.06, 0.32, 0.56, 0.36],
        [0.06, 0.40, 0.54, 0.44],
        [0.06, 0.50, 0.60, 0.55],
        [0.06, 0.82, 0.52, 0.87],
      ]) {
        fillCardRegion(
          canvas,
          tl,
          tr,
          br,
          bl,
          rect[0],
          rect[1],
          rect[2],
          rect[3],
          img.ColorRgb8(28, 36, 44),
        );
      }
    }

    test(
        '1. Detects & crops 0-degree normal KTP purely OCR-free with safe padding',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_0_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1600, height: 1200);
      img.fill(canvas, color: img.ColorRgb8(58, 46, 38));

      const tl = Offset(280, 260);
      const tr = Offset(1320, 260);
      const br = Offset(1320, 916);
      const bl = Offset(280, 916);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_0.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.isAlreadyTightlyCropped, isFalse);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width, greaterThan(outImg.height));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));
      // Pasfoto should remain on the right side for upright 0-deg capture
      final visualSide =
          KtpVisualDetector.analyzeUprightVsInvertedVisual(outImg);
      expect(visualSide.pasfotoSide, equals('right'));
    });

    test(
        '2. Detects 180-degree inverted KTP via left pasfoto & OCR arbitration',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_180_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1600, height: 1200);
      img.fill(canvas, color: img.ColorRgb8(45, 52, 60));

      // Upside-down KTP: TL/TR/BR/BL rotated 180°
      const tl = Offset(1320, 916);
      const tr = Offset(280, 916);
      const br = Offset(280, 260);
      const bl = Offset(1320, 260);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_180.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));

      // On 180° image, pasfoto lands on left side -> orientation correction flips 180°
      final visualSide =
          KtpVisualDetector.analyzeUprightVsInvertedVisual(outImg);
      expect(visualSide.pasfotoSide, equals('left'));

      // Also verify OCR orientation candidate arbitration prefers upright 180° pass
      const uprightTl = Offset(0, 0);
      const uprightTr = Offset(1600, 0);
      const uprightBr = Offset(1600, 1009);
      const uprightBl = Offset(0, 1009);

      final uprightLines = [
        _quadTextLine('PROVINSI JAWA TENGAH', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.16, 0.05, 0.84, 0.11),
        _quadTextLine('KABUPATEN PEKALONGAN', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.18, 0.11, 0.82, 0.16),
        _quadTextLine('NIK : 3326091003780012', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.05, 0.21, 0.64, 0.27),
        _quadTextLine('Nama : AMAT FAOZI', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.05, 0.30, 0.56, 0.35),
        _quadTextLine('Tempat/Tgl Lahir : PEKALONGAN, 10-03-1978', uprightTl,
            uprightTr, uprightBr, uprightBl, 0.05, 0.37, 0.65, 0.42),
        _quadTextLine('Jenis Kelamin : LAKI-LAKI', uprightTl, uprightTr,
            uprightBr, uprightBl, 0.05, 0.43, 0.52, 0.48),
        _quadTextLine('Alamat : DUSUN KAUMAN', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.05, 0.50, 0.58, 0.55),
        _quadTextLine('Agama : ISLAM', uprightTl, uprightTr, uprightBr,
            uprightBl, 0.05, 0.68, 0.45, 0.72),
        _quadTextLine('Status Perkawinan : KAWIN', uprightTl, uprightTr,
            uprightBr, uprightBl, 0.05, 0.73, 0.50, 0.77),
        _quadTextLine('Berlaku Hingga : SEUMUR HIDUP', uprightTl, uprightTr,
            uprightBr, uprightBl, 0.05, 0.85, 0.55, 0.90),
      ];
      final uprightRt =
          _recognizedFromLines(uprightLines, const Size(1600, 1009));
      final uprightModel = KtpExtractor.extractFromOcr(uprightRt);

      // Inverted 0° pass has PROVINSI at bottom, Berlaku at top, and backward text vectors
      final invLines = [
        _quadTextLine('Berlaku Hingga : SEUMUR HIDUP', uprightBr, uprightBl,
            uprightTl, uprightTr, 0.05, 0.85, 0.55, 0.90),
        _quadTextLine('NIK : 3326091003780012', uprightBr, uprightBl, uprightTl,
            uprightTr, 0.05, 0.21, 0.64, 0.27),
        _quadTextLine('PROVINSI JAWA TENGAH', uprightBr, uprightBl, uprightTl,
            uprightTr, 0.16, 0.05, 0.84, 0.11),
      ];
      final invRt = _recognizedFromLines(invLines, const Size(1600, 1009));
      final invModel = KtpExtractor.extractFromOcr(invRt);

      final choice = KtpExtractor.selectBestKtpOrientationCandidate(
        zeroRecognized: invRt,
        zeroModel: invModel,
        flippedRecognized: uprightRt,
        flippedModel: uprightModel,
        imageHeight: 1009,
      );
      expect(choice, equals('180'));
    });

    test('3. Detects & rotates 90-degree portrait KTP into landscape ID-1 card',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_90_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1000, height: 1500);
      img.fill(canvas, color: img.ColorRgb8(42, 46, 54));

      // Portrait card rotated +90 deg CW (top edge on right side)
      const tl = Offset(820, 220);
      const tr = Offset(820, 1260);
      const br = Offset(164, 1260);
      const bl = Offset(164, 220);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_rot90.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width, greaterThan(outImg.height));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));
    });

    test(
        '4. Detects & rotates 270-degree portrait KTP into landscape ID-1 card',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_270_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1000, height: 1500);
      img.fill(canvas, color: img.ColorRgb8(48, 40, 36));

      // Portrait card rotated 270 deg CW (top edge on left side)
      const tl = Offset(180, 1260);
      const tr = Offset(180, 220);
      const br = Offset(836, 220);
      const bl = Offset(836, 1260);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_rot270.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width, greaterThan(outImg.height));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));
    });

    test(
        '5. Rectifies skewed perspective trapezoid KTP purely via visual quad fit',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_persp_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1600, height: 1200);
      img.fill(canvas, color: img.ColorRgb8(54, 48, 44));

      // Perspective trapezoid (top narrower, bottom tilted)
      const tl = Offset(340, 250);
      const tr = Offset(1220, 300);
      const br = Offset(1310, 910);
      const bl = Offset(230, 820);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_persp.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width, greaterThanOrEqualTo(1400));
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));
      // Corners inside rectified output must still be card surface, not dark desk
      final cornerBotLeft = outImg.getPixel(
        (outImg.width * 0.06).round(),
        (outImg.height * 0.92).round(),
      );
      expect(cornerBotLeft.b, greaterThan(150));
    });

    test(
        '6. Isolates KTP cleanly against complex multi-color textured background',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_complex_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1600, height: 1200);
      // Striped wooden/patterned multi-tone table background
      for (int y = 0; y < canvas.height; y++) {
        for (int x = 0; x < canvas.width; x++) {
          final grain = ((x ~/ 28 + y ~/ 18) % 3) * 18;
          canvas.setPixelRgb(
            x,
            y,
            62 + grain,
            44 + (grain ~/ 2),
            34 + ((x % 40 < 12) ? 16 : 0),
          );
        }
      }

      const tl = Offset(270, 270);
      const tr = Offset(1310, 290);
      const br = Offset(1290, 935);
      const bl = Offset(250, 915);
      drawSyntheticKtpOnCanvas(canvas, tl, tr, br, bl);

      final file = File('${tmpDir.path}/ktp_complex.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.croppedFile, isNotNull);

      final outImg =
          img.decodeImage(await cropResult.croppedFile!.readAsBytes())!;
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.06));
      final side = KtpVisualDetector.analyzeUprightVsInvertedVisual(outImg);
      expect(side.pasfotoSide, equals('right'));
    });

    test('7. Preserves pre-cropped manual ID-1 photo without lossy re-crop',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_manual_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1400, height: 883);
      drawSyntheticKtpOnCanvas(
        canvas,
        const Offset(0, 0),
        const Offset(1400, 0),
        const Offset(1400, 883),
        const Offset(0, 883),
      );

      final file = File('${tmpDir.path}/manual_cropped.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isTrue);
      expect(cropResult.isAlreadyTightlyCropped, isTrue);
      expect(cropResult.method, equals('already_cropped_id1'));
      expect(cropResult.croppedFile, isNull);
      expect(cropResult.effectiveImageForOcr.path, equals(file.path));
    });

    test('8. Rejects non-KTP image and keeps original fallback', () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_nonktp_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      // Tall portrait white receipt with uniform black stripes (no ID-1 card quad)
      final canvas = img.Image(width: 800, height: 1400);
      img.fill(canvas, color: img.ColorRgb8(245, 245, 245));
      for (int y = 120; y < 1200; y += 70) {
        img.fillRect(
          canvas,
          x1: 80,
          y1: y,
          x2: 700,
          y2: y + 18,
          color: img.ColorRgb8(30, 30, 30),
        );
      }

      final file = File('${tmpDir.path}/non_ktp_receipt.jpg');
      await file.writeAsBytes(img.encodeJpg(canvas, quality: 92));

      final cropResult = await KtpExtractor.detectAndCropKtp(file);
      expect(cropResult.detected, isFalse);
      expect(cropResult.croppedFile, isNull);
      expect(cropResult.effectiveImageForOcr.path, equals(file.path));
    });

    test(
        '9. Populates normalized debug file, dimensions, corners, timing & fallback reason for Inspector',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_ocf_dbg_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1500, height: 1100);
      img.fill(canvas, color: img.ColorRgb8(50, 44, 38));
      drawSyntheticKtpOnCanvas(
        canvas,
        const Offset(240, 220),
        const Offset(1260, 220),
        const Offset(1260, 864),
        const Offset(240, 864),
      );
      final ktpFile = File('${tmpDir.path}/ktp_debug.jpg');
      await ktpFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final res = await KtpExtractor.detectAndCropKtp(
        ktpFile,
        saveNormalizedDebugFile: true,
      );
      expect(res.detected, isTrue);
      expect(res.normalizedFile, isNotNull);
      expect(res.normalizedFile!.existsSync(), isTrue);
      expect(res.sourceWidth, equals(1500));
      expect(res.sourceHeight, equals(1100));
      expect(res.croppedWidth, greaterThanOrEqualTo(1400));
      expect(res.croppedHeight, greaterThan(800));
      expect(res.corners, isNotNull);
      expect(res.cropDurationMs, greaterThanOrEqualTo(0));
      expect(res.fallbackReason, isNull);

      final blank = img.Image(width: 800, height: 600);
      img.fill(blank, color: img.ColorRgb8(230, 230, 230));
      final blankFile = File('${tmpDir.path}/blank.jpg');
      await blankFile.writeAsBytes(img.encodeJpg(blank, quality: 90));

      final fbRes = await KtpExtractor.detectAndCropKtp(
        blankFile,
        saveNormalizedDebugFile: true,
      );
      expect(fbRes.detected, isFalse);
      expect(fbRes.normalizedFile, isNotNull);
      expect(fbRes.sourceWidth, equals(800));
      expect(fbRes.sourceHeight, equals(600));
      expect(fbRes.fallbackReason, isNotNull);
      expect(fbRes.fallbackReason, isNotEmpty);
    });

    test(
        '10. Detects dark-navy pasfoto on cyan KTP accurately at 0 deg (right) and 180 deg (left)',
        () async {
      final card0 = img.Image(width: 1400, height: 883);
      // Light-cyan KTP card body (simulating realistic indoor balance where cyan B is strong)
      drawSyntheticKtpOnCanvas(
        card0,
        const Offset(0, 0),
        const Offset(1400, 0),
        const Offset(1400, 883),
        const Offset(0, 883),
        cardColor: img.ColorRgb8(86, 175, 212),
        // Dark navy-blue pasfoto backdrop
        pasfotoColor: img.ColorRgb8(14, 20, 96),
      );
      final side0 = KtpVisualDetector.analyzeUprightVsInvertedVisual(card0);
      expect(side0.pasfotoSide, equals('right'));

      final card180 = img.copyRotate(card0, angle: 180);
      final side180 = KtpVisualDetector.analyzeUprightVsInvertedVisual(card180);
      expect(side180.pasfotoSide, equals('left'));
    });

    test(
        '11. Generates only requested targeted zoom bands without encoding unused bands',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_zoom_tags_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final card = img.Image(width: 1400, height: 883);
      img.fill(card, color: img.ColorRgb8(180, 218, 240));
      final cardFile = File('${tmpDir.path}/card.jpg');
      await cardFile.writeAsBytes(img.encodeJpg(card, quality: 92));

      final upperOnly = await DocumentCropper.createZoomedKtpBands(
        cardFile,
        onlyTags: const ['upper'],
      );
      expect(upperOnly.length, equals(1));
      expect(upperOnly.first.path, contains('_upper_'));
      for (final f in upperOnly) {
        if (await f.exists()) await f.delete();
      }

      final lowerOnly = await DocumentCropper.createZoomedKtpBands(
        cardFile,
        onlyTags: const ['lower'],
      );
      expect(lowerOnly.length, equals(1));
      expect(lowerOnly.first.path, contains('_lower_'));
      for (final f in lowerOnly) {
        if (await f.exists()) await f.delete();
      }
    });
  });

  group(
      'Separated Detection / Extraction / Validation & Field Verification Audit',
      () {
    TextLine customConfLine(
      String text,
      Rect box, {
      double? confidence = 0.92,
    }) {
      return TextLine(
        text: text,
        elements: const [],
        boundingBox: box,
        recognizedLanguages: const ['id'],
        cornerPoints: [
          Point<int>(box.left.round(), box.top.round()),
          Point<int>(box.right.round(), box.top.round()),
          Point<int>(box.right.round(), box.bottom.round()),
          Point<int>(box.left.round(), box.bottom.round()),
        ],
        confidence: confidence,
        angle: 0.0,
      );
    }

    RecognizedText beniStyleRecognized({
      String nikText = '2105042604950001',
      double nikConf = 0.94,
      double genderConf = 0.92,
      double addressConf = 0.90,
      String addressText = 'JL. BATU ABLAI',
    }) {
      final lines = [
        customConfLine(
            'PROVINSI KEPULAUAN RIAU', const Rect.fromLTWH(200, 40, 600, 40)),
        customConfLine('KABUPATEN KEPULAUAN ANAMBAS',
            const Rect.fromLTWH(180, 82, 640, 40)),
        customConfLine('NIK', const Rect.fromLTWH(60, 150, 90, 42)),
        customConfLine(nikText, const Rect.fromLTWH(260, 150, 420, 42),
            confidence: nikConf),
        customConfLine('Nama', const Rect.fromLTWH(60, 210, 110, 32)),
        customConfLine(
            ': BENI AFRIANTO', const Rect.fromLTWH(260, 210, 280, 32)),
        customConfLine(
            'Tempat/Tgl Lahir', const Rect.fromLTWH(60, 248, 170, 32)),
        customConfLine(
            ': MENGKAIT, 26-04-1995', const Rect.fromLTWH(260, 248, 340, 32)),
        customConfLine('Jenis Kelamin', const Rect.fromLTWH(60, 286, 150, 32),
            confidence: genderConf),
        customConfLine(': LAKI-LAKI', const Rect.fromLTWH(260, 286, 180, 32),
            confidence: genderConf),
        customConfLine('Alamat', const Rect.fromLTWH(60, 324, 110, 32),
            confidence: addressConf),
        customConfLine(': $addressText', const Rect.fromLTWH(260, 324, 240, 32),
            confidence: addressConf),
        customConfLine('RT/RW', const Rect.fromLTWH(80, 362, 100, 32)),
        customConfLine(': 001 / 001', const Rect.fromLTWH(260, 362, 160, 32)),
        customConfLine('Kel/Desa', const Rect.fromLTWH(80, 400, 120, 32)),
        customConfLine(
            ': KELURAHAN TEREMPA', const Rect.fromLTWH(260, 400, 260, 32)),
        customConfLine('Kecamatan', const Rect.fromLTWH(80, 438, 140, 32)),
        customConfLine(': SIANTAN', const Rect.fromLTWH(260, 438, 160, 32)),
        customConfLine('Agama', const Rect.fromLTWH(60, 476, 100, 32)),
        customConfLine(': KATOLIK', const Rect.fromLTWH(260, 476, 160, 32)),
        customConfLine('Status Perkawinan : BELUM KAWIN',
            const Rect.fromLTWH(60, 514, 420, 32)),
        customConfLine('Pekerjaan', const Rect.fromLTWH(60, 552, 120, 32)),
        customConfLine(
            ': PELAJAR/MAHASISWA', const Rect.fromLTWH(260, 552, 300, 32)),
        customConfLine(
            'Kewarganegaraan : WNI', const Rect.fromLTWH(60, 590, 300, 32)),
        customConfLine('Berlaku Hingga : 26-04-2017',
            const Rect.fromLTWH(60, 628, 360, 32)),
      ];
      return _recognizedFromLines(lines, const Size(1200, 800));
    }

    test('A. Crop succeeded + OCR succeeded separates all 3 statuses as green',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_sep_ok_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1400, height: 1000);
      img.fill(canvas, color: img.ColorRgb8(40, 38, 36));
      final inputFile = File('${tmpDir.path}/input.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 90));

      final cropResult = KtpCropResult(
        detected: true,
        croppedFile: inputFile,
        inputFile: inputFile,
        method: 'visual_quad',
        confidence: 0.94,
      );
      final model = KtpExtractor.extractFromOcr(beniStyleRecognized());
      final readability = KtpExtractor.validateKtpReadability(model);

      final pipeline = KtpExtractionPipelineResult(
        cropResult: cropResult,
        ktpModel: model,
        readability: readability,
        selectedOrientationDegrees: 0,
        ocrInputFile: cropResult.effectiveImageForOcr,
      );

      expect(pipeline.documentDetectionStatus,
          equals(KtpDocumentDetectionStatus.detected));
      expect(pipeline.documentExtractionStatus,
          equals(KtpOcrExtractionStatus.extracted));
      expect(pipeline.dataValidationStatus,
          equals(KtpDataValidationStatus.readyForDukcapil));
      expect(model.isStructurallyValid, isTrue);
      expect(model.isDukcapilReady, isTrue);
      expect(model.fieldsNeedingVerification, isEmpty);
    });

    test(
        'B. Crop failed (fallback_original) + OCR succeeded preserves crop metadata without marking OCR failed',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_sep_fb_ok_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final inputFile = File('${tmpDir.path}/hand_held.jpg');
      await inputFile
          .writeAsBytes(img.encodeJpg(img.Image(width: 1200, height: 800)));

      const fbReason =
          'Batas 4 sudut KTP belum meyakinkan secara visual; menggunakan gambar asli.';
      final cropResult = KtpCropResult(
        detected: false,
        croppedFile: null,
        inputFile: inputFile,
        method: 'fallback_original',
        statusMessage: fbReason,
        fallbackReason: fbReason,
      );
      expect(cropResult.effectiveImageForOcr.path, equals(inputFile.path));

      final model = KtpExtractor.extractFromOcr(beniStyleRecognized());
      final readability = KtpExtractor.validateKtpReadability(model);
      final pipeline = KtpExtractionPipelineResult(
        cropResult: cropResult,
        ktpModel: model,
        readability: readability,
        selectedOrientationDegrees: 0,
        ocrInputFile: cropResult.effectiveImageForOcr,
      );

      expect(pipeline.cropResult.detected, isFalse);
      expect(pipeline.cropResult.croppedFile, isNull);
      expect(pipeline.cropResult.fallbackReason, equals(fbReason));
      expect(pipeline.documentDetectionStatus,
          equals(KtpDocumentDetectionStatus.fallbackOriginal));
      expect(pipeline.hasExtractedData, isTrue);
      expect(pipeline.documentExtractionStatus,
          equals(KtpOcrExtractionStatus.extracted));
      expect(pipeline.dataValidationStatus,
          equals(KtpDataValidationStatus.readyForDukcapil));
    });

    test(
        'C. Crop failed + OCR failed reports fallbackOriginal and failed extraction cleanly',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('ktp_sep_both_fail_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final inputFile = File('${tmpDir.path}/blank.jpg');
      await inputFile
          .writeAsBytes(img.encodeJpg(img.Image(width: 800, height: 600)));

      final cropResult = KtpCropResult(
        detected: false,
        croppedFile: null,
        inputFile: inputFile,
        method: 'fallback_original',
        fallbackReason: 'Not a KTP',
      );
      final model = KtpExtractor.extractFromOcr(
        _recognizedFromLines(const [], const Size(800, 600)),
      );
      final readability = KtpExtractor.validateKtpReadability(model);
      final pipeline = KtpExtractionPipelineResult(
        cropResult: cropResult,
        ktpModel: model,
        readability: readability,
        selectedOrientationDegrees: 0,
        ocrInputFile: cropResult.effectiveImageForOcr,
      );

      expect(pipeline.documentDetectionStatus,
          equals(KtpDocumentDetectionStatus.fallbackOriginal));
      expect(pipeline.hasExtractedData, isFalse);
      expect(pipeline.documentExtractionStatus,
          equals(KtpOcrExtractionStatus.failed));
      expect(pipeline.dataValidationStatus,
          equals(KtpDataValidationStatus.unreadableOrIncomplete));
    });

    test(
        'D. Field extracted cleanly with low OCR line confidence (<0.70) keeps needsVerification status',
        () {
      // Exact text on gender ('LAKI-LAKI') & address ('JLBATU ABLAI'), but line confidence is 0.62
      final rt = beniStyleRecognized(
        genderConf: 0.62,
        addressConf: 0.62,
        addressText: 'JLBATU ABLAI',
      );
      final model = KtpExtractor.extractFromOcr(rt);
      final readability = KtpExtractor.validateKtpReadability(
        model,
        options: const KtpValidationOptions(strictReadability: false),
      );
      final pipeline = KtpExtractionPipelineResult(
        cropResult: KtpCropResult(
          detected: false,
          croppedFile: null,
          inputFile: File('/tmp/dummy.jpg'),
          method: 'fallback_original',
        ),
        ktpModel: model,
        readability: readability,
        selectedOrientationDegrees: 0,
        ocrInputFile: File('/tmp/dummy.jpg'),
      );

      expect(model.gender, equals('LAKI-LAKI'));
      expect(model.address, equals('JLBATU ABLAI'));
      expect(model.fieldConfidences['gender'], closeTo(0.62, 0.01));
      expect(model.fieldConfidences['address'], closeTo(0.62, 0.01));
      expect(
          model.fieldsNeedingVerification, containsAll(['gender', 'address']));
      expect(model.isStructurallyValid, isTrue);
      expect(model.isDukcapilReady, isFalse);
      expect(pipeline.documentExtractionStatus,
          equals(KtpOcrExtractionStatus.extracted));
      expect(pipeline.dataValidationStatus,
          equals(KtpDataValidationStatus.needsVerification));
    });

    test(
        'E. Exact-match NIK repaired from non-digit OCR char (L->6 in 2105042L04950001) remains flagged for verification',
        () {
      final rt = beniStyleRecognized(
        nikText: ':2105042L04950001',
        nikConf: 0.94,
      );
      final model = KtpExtractor.extractFromOcr(rt);

      expect(model.nik, equals('2105042604950001'));
      expect(model.isStructurallyValid, isTrue);
      expect(model.fieldsNeedingVerification, contains('nik'));
      expect(model.isDukcapilReady, isFalse);
      expect(
        model.validationNotes.any((n) => n.contains('normalisasi/fallback')),
        isTrue,
      );
    });
  });
}
