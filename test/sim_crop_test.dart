import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/models/smart_document_type.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';

void _fillQuad(
  img.Image canvas,
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl,
  img.Color color,
) {
  final minX = max(0, [tl.dx, tr.dx, br.dx, bl.dx].reduce(min).floor());
  final maxX =
      min(canvas.width - 1, [tl.dx, tr.dx, br.dx, bl.dx].reduce(max).ceil());
  final minY = max(0, [tl.dy, tr.dy, br.dy, bl.dy].reduce(min).floor());
  final maxY =
      min(canvas.height - 1, [tl.dy, tr.dy, br.dy, bl.dy].reduce(max).ceil());

  double cross(Offset a, Offset b, double px, double py) =>
      (b.dx - a.dx) * (py - a.dy) - (b.dy - a.dy) * (px - a.dx);

  for (int y = minY; y <= maxY; y++) {
    for (int x = minX; x <= maxX; x++) {
      final c1 = cross(tl, tr, x.toDouble(), y.toDouble());
      final c2 = cross(tr, br, x.toDouble(), y.toDouble());
      final c3 = cross(br, bl, x.toDouble(), y.toDouble());
      final c4 = cross(bl, tl, x.toDouble(), y.toDouble());
      if ((c1 >= 0 && c2 >= 0 && c3 >= 0 && c4 >= 0) ||
          (c1 <= 0 && c2 <= 0 && c3 <= 0 && c4 <= 0)) {
        canvas.setPixel(x, y, color);
      }
    }
  }
}

Offset _mapCardPt(
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl,
  double uFrac,
  double vFrac,
) {
  final top = Offset.lerp(tl, tr, uFrac)!;
  final bot = Offset.lerp(bl, br, uFrac)!;
  return Offset.lerp(top, bot, vFrac)!;
}

RecognizedText _buildSimRecognized(
  Offset tl,
  Offset tr,
  Offset br,
  Offset bl, {
  bool includeCarmudiNoise = true,
}) {
  TextLine mk(String text, double u1, double v1, double u2, double v2) {
    final p0 = _mapCardPt(tl, tr, br, bl, u1, v1);
    final p1 = _mapCardPt(tl, tr, br, bl, u2, v1);
    final p2 = _mapCardPt(tl, tr, br, bl, u2, v2);
    final p3 = _mapCardPt(tl, tr, br, bl, u1, v2);
    final minX = [p0.dx, p1.dx, p2.dx, p3.dx].reduce(min);
    final maxX = [p0.dx, p1.dx, p2.dx, p3.dx].reduce(max);
    final minY = [p0.dy, p1.dy, p2.dy, p3.dy].reduce(min);
    final maxY = [p0.dy, p1.dy, p2.dy, p3.dy].reduce(max);
    return TextLine(
      text: text,
      elements: const [],
      boundingBox: Rect.fromLTRB(minX, minY, maxX, maxY),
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

  final lines = <TextLine>[
    mk('INDONESIA', 0.28, 0.08, 0.56, 0.14),
    mk('SURAT IZIN MENGEMUDI', 0.28, 0.15, 0.58, 0.19),
    mk('DRIVING LICENSE', 0.68, 0.12, 0.92, 0.16),
    mk('A', 0.78, 0.17, 0.83, 0.23),
    mk('1127-6312-000091', 0.62, 0.25, 0.93, 0.30),
    mk('1. REFDY ANDRI', 0.31, 0.35, 0.60, 0.40),
    mk('2. BUKIT TINGGI, 17-12-1963', 0.31, 0.41, 0.72, 0.46),
    mk('3. O - PRIA', 0.31, 0.47, 0.50, 0.52),
    mk('4. KOMP. POLRI PENGADEGAN', 0.31, 0.53, 0.74, 0.58),
    mk('JAKARTA SELATAN', 0.34, 0.62, 0.64, 0.67),
    mk('5. POLRI', 0.31, 0.69, 0.48, 0.74),
    mk('6. METRO JAYA', 0.31, 0.76, 0.54, 0.81),
    mk('15-07-2024', 0.74, 0.84, 0.93, 0.89),
  ];

  if (includeCarmudiNoise) {
    lines.add(
      TextLine(
        text: 'Syarat Perpanjang SIM Online dan Biaya - Carmudi',
        elements: const [],
        boundingBox: const Rect.fromLTRB(40, 790, 900, 830),
        recognizedLanguages: const ['id'],
        cornerPoints: const [
          Point<int>(40, 790),
          Point<int>(900, 790),
          Point<int>(900, 830),
          Point<int>(40, 830),
        ],
        confidence: 0.9,
        angle: 0.0,
      ),
    );
    lines.add(
      TextLine(
        text: 'Buka >',
        elements: const [],
        boundingBox: const Rect.fromLTRB(860, 835, 960, 865),
        recognizedLanguages: const ['id'],
        cornerPoints: const [
          Point<int>(860, 835),
          Point<int>(960, 835),
          Point<int>(960, 865),
          Point<int>(860, 865),
        ],
        confidence: 0.9,
        angle: 0.0,
      ),
    );
  }

  return RecognizedText(
    text: lines.map((l) => l.text).join('\n'),
    blocks: [
      TextBlock(
        text: lines.map((l) => l.text).join('\n'),
        lines: lines,
        boundingBox: const Rect.fromLTRB(0, 0, 1200, 900),
        recognizedLanguages: const ['id'],
        cornerPoints: const [
          Point<int>(0, 0),
          Point<int>(1200, 0),
          Point<int>(1200, 900),
          Point<int>(0, 900),
        ],
      ),
    ],
  );
}

void main() {
  group('SIM Smart Crop & Perspective Unwarp Tests', () {
    test(
        'Rectifies non-orthogonal perspective trapezoid SIM card and excludes skin + external noise',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('sim_trapezoid_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      // Background: warm skin-tone fingers & dark desk/website
      final canvas = img.Image(width: 1200, height: 900);
      img.fill(canvas, color: img.ColorRgb8(155, 112, 88));

      // Non-rectangular, tilted trapezoid SIM quad (top narrower, skewed +10 deg, non-90 deg corners)
      const tl = Offset(210, 140);
      const tr = Offset(940, 210);
      const br = Offset(1020, 690);
      const bl = Offset(140, 590);

      // Card plastic body (cool silver-white)
      _fillQuad(canvas, tl, tr, br, bl, img.ColorRgb8(230, 236, 244));
      // Top crimson red header strip (top 22% of card)
      final hBl = _mapCardPt(tl, tr, br, bl, 0.0, 0.22);
      final hBr = _mapCardPt(tl, tr, br, bl, 1.0, 0.22);
      _fillQuad(canvas, tl, tr, hBr, hBl, img.ColorRgb8(200, 22, 32));

      final inputFile = File('${tmpDir.path}/sim_trapezoid.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final recognized =
          _buildSimRecognized(tl, tr, br, bl, includeCarmudiNoise: true);

      final croppedFile = await DocumentCropper.cropDocumentWithRecognizedText(
        inputFile,
        SmartDocumentType.sim,
        recognized,
      );

      expect(croppedFile, isNotNull);
      final outImg = img.decodeImage(await croppedFile!.readAsBytes())!;

      // Output is clean ID-1 landscape ratio (1600 x ~1009)
      expect(outImg.width, 1600);
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.03));

      // Top center pixel inside rectified card MUST be crimson red header, NOT warm skin background
      final topPixel =
          outImg.getPixel(outImg.width ~/ 2, (outImg.height * 0.10).round());
      expect(topPixel.r, greaterThan(150));
      expect(topPixel.r - topPixel.b, greaterThan(90));

      // Bottom-left and bottom-right interior corners MUST be cool silver-white card plastic,
      // proving tilted non-orthogonal corners were tightly unwarped without desk/Carmudi background!
      final botLeft = outImg.getPixel(
          (outImg.width * 0.06).round(), (outImg.height * 0.90).round());
      final botRight = outImg.getPixel(
          (outImg.width * 0.94).round(), (outImg.height * 0.90).round());
      expect(botLeft.b, greaterThan(180));
      expect(botRight.b, greaterThan(180));
    });

    test('Handles strongly tilted (-14 deg) classic SIM rotation cleanly',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('sim_rotated_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1200, height: 900);
      img.fill(canvas, color: img.ColorRgb8(35, 40, 48));

      const double angle = -14.0 * pi / 180.0;
      const double w = 740;
      const double h = w / 1.5858;
      const center = Offset(600, 430);

      Offset rot(double dx, double dy) => Offset(
            center.dx + dx * cos(angle) - dy * sin(angle),
            center.dy + dx * sin(angle) + dy * cos(angle),
          );

      final tl = rot(-w / 2, -h / 2);
      final tr = rot(w / 2, -h / 2);
      final br = rot(w / 2, h / 2);
      final bl = rot(-w / 2, h / 2);

      _fillQuad(canvas, tl, tr, br, bl, img.ColorRgb8(232, 238, 245));
      final hBl = _mapCardPt(tl, tr, br, bl, 0.0, 0.22);
      final hBr = _mapCardPt(tl, tr, br, bl, 1.0, 0.22);
      _fillQuad(canvas, tl, tr, hBr, hBl, img.ColorRgb8(198, 20, 30));

      final inputFile = File('${tmpDir.path}/sim_rot_neg14.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final recognized =
          _buildSimRecognized(tl, tr, br, bl, includeCarmudiNoise: true);
      final croppedFile = await DocumentCropper.cropDocumentWithRecognizedText(
        inputFile,
        SmartDocumentType.sim,
        recognized,
      );

      expect(croppedFile, isNotNull);
      final outImg = img.decodeImage(await croppedFile!.readAsBytes())!;
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.03));

      final topHeader =
          outImg.getPixel(outImg.width ~/ 2, (outImg.height * 0.12).round());
      final body = outImg.getPixel(
          (outImg.width * 0.12).round(), (outImg.height * 0.65).round());
      expect(topHeader.r - topHeader.b, greaterThan(90));
      expect(body.b, greaterThan(180));
    });

    test(
        'Handles reverse-trapezoid blue/silver Smart SIM with +12 deg tilt on grey screen',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('sim_smart_trap_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final canvas = img.Image(width: 1200, height: 900);
      // Grey/warm desktop webpage background outside card
      img.fill(canvas, color: img.ColorRgb8(185, 175, 160));

      // Top wider than bottom, rotated ~+12 deg, skewed non-perpendicular edges
      const tl = Offset(140, 120);
      const tr = Offset(980, 260);
      const br = Offset(880, 690);
      const bl = Offset(210, 560);

      _fillQuad(canvas, tl, tr, br, bl, img.ColorRgb8(236, 240, 246));
      final hBl = _mapCardPt(tl, tr, br, bl, 0.0, 0.22);
      final hBr = _mapCardPt(tl, tr, br, bl, 1.0, 0.22);
      // Blue Smart SIM header banner
      _fillQuad(canvas, tl, tr, hBr, hBl, img.ColorRgb8(28, 76, 178));

      final inputFile = File('${tmpDir.path}/sim_smart_trap.jpg');
      await inputFile.writeAsBytes(img.encodeJpg(canvas, quality: 95));

      final recognized =
          _buildSimRecognized(tl, tr, br, bl, includeCarmudiNoise: true);
      final croppedFile = await DocumentCropper.cropDocumentWithRecognizedText(
        inputFile,
        SmartDocumentType.sim,
        recognized,
      );

      expect(croppedFile, isNotNull);
      final outImg = img.decodeImage(await croppedFile!.readAsBytes())!;
      expect(outImg.width, 1600);
      expect(outImg.width / outImg.height, closeTo(1.5858, 0.03));

      final topHeader =
          outImg.getPixel(outImg.width ~/ 2, (outImg.height * 0.12).round());
      final botLeft = outImg.getPixel(
          (outImg.width * 0.06).round(), (outImg.height * 0.90).round());
      final botRight = outImg.getPixel(
          (outImg.width * 0.94).round(), (outImg.height * 0.90).round());

      expect(topHeader.b - topHeader.r, greaterThan(80));
      expect(botLeft.b, greaterThan(200));
      expect(botRight.b, greaterThan(200));
    });
  });
}
