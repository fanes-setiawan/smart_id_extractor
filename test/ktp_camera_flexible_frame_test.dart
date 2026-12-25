import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/ui/custom_snackbar.dart';
import 'package:smart_id_extractor/utils/ktp_live_tracker.dart';
import 'package:smart_id_extractor/utils/ktp_quality_diagnostics.dart';
import 'package:smart_id_extractor/utils/ktp_visual_detector.dart';
import 'package:smart_id_extractor/utils/utils.dart';

void main() {
  group('CardCorners Flexible Frame Tests', () {
    test('Calculates center, dimensions, and bounding box correctly', () {
      const corners = CardCorners(
        topLeft: Offset(10, 10),
        topRight: Offset(110, 10),
        bottomRight: Offset(110, 60),
        bottomLeft: Offset(10, 60),
      );

      expect(corners.center, equals(const Offset(60, 35)));
      expect(corners.width, equals(100.0));
      expect(corners.height, equals(50.0));
      expect(corners.angleDegrees, equals(0.0));
      expect(corners.boundingBox, equals(const Rect.fromLTRB(10, 10, 110, 60)));
    });

    test('Creates closed quadrilateral Path correctly', () {
      const corners = CardCorners(
        topLeft: Offset(20, 20),
        topRight: Offset(120, 25),
        bottomRight: Offset(115, 85),
        bottomLeft: Offset(15, 80),
      );

      final path = corners.toPath();
      expect(path, isA<Path>());
      expect(path.getBounds(), equals(corners.boundingBox));
    });

    test('Performs smooth linear interpolation (lerp) without jitter', () {
      const a = CardCorners(
        topLeft: Offset(0, 0),
        topRight: Offset(100, 0),
        bottomRight: Offset(100, 50),
        bottomLeft: Offset(0, 50),
      );

      const b = CardCorners(
        topLeft: Offset(10, 20),
        topRight: Offset(110, 20),
        bottomRight: Offset(110, 70),
        bottomLeft: Offset(10, 70),
      );

      final mid = CardCorners.lerp(a, b, 0.5);
      expect(mid.topLeft, equals(const Offset(5, 10)));
      expect(mid.topRight, equals(const Offset(105, 10)));
      expect(mid.bottomRight, equals(const Offset(105, 60)));
      expect(mid.bottomLeft, equals(const Offset(5, 60)));
    });

    test('Creates corners from Rect with rotation angle (Posisi 2 & 4)', () {
      const rect = Rect.fromLTWH(100, 100, 200, 100);
      final corners0 = CardCorners.fromRect(rect, 0.0);
      expect(corners0.topLeft, equals(rect.topLeft));
      expect(corners0.topRight, equals(rect.topRight));

      // 90 degree clockwise rotation around center (200, 150)
      final corners90 = CardCorners.fromRect(rect, 90.0);
      expect(corners90.center.dx, closeTo(200.0, 0.01));
      expect(corners90.center.dy, closeTo(150.0, 0.01));
      expect(corners90.angleDegrees, closeTo(90.0, 0.01));
    });
  });

  group('KtpCameraScreen Configuration Tests', () {
    test(
        'KtpCameraScreen has configurable focusHoldDurationMs, enableGallery, and loadingColor',
        () {
      const screenDefault = KtpCameraScreen();
      expect(screenDefault.autoCapture, isTrue);
      expect(screenDefault.focusHoldDurationMs, equals(1300));
      expect(screenDefault.enableGallery, isTrue);
      expect(screenDefault.loadingColor, equals(const Color(0xFFF59E0B)));

      const screenCustom = KtpCameraScreen(
        autoCapture: true,
        focusHoldDurationMs: 1500,
        title: 'Custom Focus Delay',
        enableGallery: false,
        loadingColor: Color(0xFF8B5CF6),
      );
      expect(screenCustom.focusHoldDurationMs, equals(1500));
      expect(screenCustom.title, equals('Custom Focus Delay'));
      expect(screenCustom.enableGallery, isFalse);
      expect(screenCustom.loadingColor, equals(const Color(0xFF8B5CF6)));
    });
  });

  group('Pre-OCR Image Quality Diagnostics & Error Lifecycle Tests', () {
    test('Computes higher sharpness on crisp text card than blurred/flat card',
        () {
      // 1. Crisp synthetic KTP-like card with high-contrast text rows
      final crisp = img.Image(width: 400, height: 252);
      img.fill(crisp, color: img.ColorRgb8(185, 218, 232));
      for (int y = 40; y <= 200; y += 22) {
        img.fillRect(
          crisp,
          x1: 30,
          y1: y,
          x2: 260,
          y2: y + 7,
          color: img.ColorRgb8(20, 28, 36),
        );
      }
      final crispMetrics = KtpQualityDiagnostics.inspectImage(crisp);

      // 2. Flat / severely out-of-focus card with no crisp edges
      final flat = img.Image(width: 400, height: 252);
      img.fill(flat, color: img.ColorRgb8(185, 218, 232));
      final flatMetrics = KtpQualityDiagnostics.inspectImage(flat);

      // 3. Glare-heavy card with saturated specular patch
      final glareImg = img.Image.from(crisp);
      img.fillRect(
        glareImg,
        x1: 120,
        y1: 70,
        x2: 300,
        y2: 180,
        color: img.ColorRgb8(255, 255, 255),
      );
      final glareMetrics = KtpQualityDiagnostics.inspectImage(glareImg);

      expect(
          crispMetrics.sharpnessScore, greaterThan(flatMetrics.sharpnessScore));
      expect(crispMetrics.brightnessScore, inInclusiveRange(150.0, 220.0));
      expect(crispMetrics.glareScore, equals(0.0));
      expect(glareMetrics.glareScore, greaterThan(0.20));
    });

    test(
        'Clear fully-extracted KTP passes readability even when multi-pass review flags cap fieldValidationConfidence to 0.64, while blurry/incomplete low-conf still rejects',
        () {
      const readableClearKtpNeedsReview = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        placeBirth: 'GUNUNGKIDUL',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG III',
        rt: '001',
        rw: '007',
        subDistrict: 'TEPUS',
        district: 'TEPUS',
        province: 'DAERAH ISTIMEWA YOGYAKARTA',
        city: 'KABUPATEN GUNUNGKIDUL',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        occupation: 'PELAJAR/MAHASISWA',
        nationality: 'WNI',
        validUntil: 'SEUMUR HIDUP',
        confidenceScore: 0.90,
        pipelineConfidence: 1.00,
        textConfidence: 0.66,
        fieldValidationConfidence: 0.64,
        addressMatchConfidence: 1.00,
        fieldsNeedingVerification: ['nik', 'name', 'gender', 'address'],
        isStructurallyValid: true,
        isDukcapilReady: false,
        rawText:
            'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nKABUPATEN GUNUNGKIDUL\nNIK 3403071401030001\nNama FANES SETIAWAN',
      );

      final clearReadability =
          KtpExtractor.validateKtpReadability(readableClearKtpNeedsReview);
      expect(clearReadability.isValid, isTrue);
      expect(readableClearKtpNeedsReview.isDukcapilReady, isFalse);

      // True low-quality / incomplete extraction with low fieldValidationConfidence still rejects.
      const incompleteLowFieldConf = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        placeBirth: 'GUNUNGKIDUL',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG III',
        rt: '001',
        rw: '007',
        subDistrict: 'TEPUS',
        district: 'TEPUS',
        province: 'DAERAH ISTIMEWA YOGYAKARTA',
        city: 'KABUPATEN GUNUNGKIDUL',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        occupation: 'PELAJAR/MAHASISWA',
        nationality: 'WNI',
        confidenceScore: 0.90,
        pipelineConfidence: 0.92,
        textConfidence: 0.66,
        fieldValidationConfidence: 0.62,
        addressMatchConfidence: 0.70,
        isStructurallyValid: true,
        isDukcapilReady: false,
        rawText:
            'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nKABUPATEN GUNUNGKIDUL\nNIK 3403071401030001\nNama FANES SETIAWAN',
      );

      final lowReadability =
          KtpExtractor.validateKtpReadability(incompleteLowFieldConf);
      expect(lowReadability.isValid, isFalse);
      expect(
        lowReadability.errorMessage,
        contains('Foto KTP Anda kurang jelas atau terkena pantulan cahaya'),
      );
      final reason = KtpQualityDiagnostics.describeRejectionReason(
        model: incompleteLowFieldConf,
        readability: lowReadability,
      );
      expect(reason, equals('fieldValidationConfidence=0.62<0.65'));
    });

    test(
        'detectAndCropKtp + KtpQualityDiagnostics evaluates clean card corners without rejecting clear frame',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('ktp_diag_test_');
      try {
        // Dark desk background containing a bright rectangular KTP card with dark text & red pasfoto
        final frame = img.Image(width: 800, height: 600);
        img.fill(frame, color: img.ColorRgb8(28, 30, 34));
        img.fillRect(
          frame,
          x1: 110,
          y1: 115,
          x2: 690,
          y2: 481,
          color: img.ColorRgb8(180, 215, 232),
        );
        img.fillRect(
          frame,
          x1: 540,
          y1: 190,
          x2: 655,
          y2: 335,
          color: img.ColorRgb8(185, 42, 42),
        );
        for (int y = 160; y <= 430; y += 26) {
          img.fillRect(
            frame,
            x1: 145,
            y1: y,
            x2: 490,
            y2: y + 8,
            color: img.ColorRgb8(24, 30, 36),
          );
        }
        final file = File('${tmpDir.path}/card.jpg');
        await file.writeAsBytes(img.encodeJpg(frame, quality: 92));

        final cropResult = await KtpVisualDetector.detectAndCrop(file);
        final metrics = await KtpQualityDiagnostics.inspectFile(
          cropResult.effectiveImageForOcr,
        );

        expect(cropResult.detected, isTrue);
        expect(cropResult.corners, isNotNull);
        expect(cropResult.confidence, greaterThan(0.5));
        expect(metrics.sharpnessScore, greaterThan(1.0));
        expect(metrics.glareScore, lessThan(0.15));
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
        'Error snackbar from previous failed frame is cleared immediately when new scan starts',
        (tester) async {
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(390, 844),
          builder: (_, __) => MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedCtx = context;
                  return const Center(child: Text('Scanner Ready'));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Simulate previous non-KTP frame showing error snackbar
      showCustomSnackBar(
        capturedCtx,
        'Foto KTP Anda kurang jelas atau terkena pantulan cahaya. Ulangi foto agar semua data terbaca jelas.',
      );
      await tester.pump();
      expect(
        find.textContaining('Foto KTP Anda kurang jelas'),
        findsOneWidget,
      );

      // 2. Simulate new scan starting (loading / valid frame transition) -> clearSnackBars()
      ScaffoldMessenger.maybeOf(capturedCtx)?.clearSnackBars();
      await tester.pump();
      expect(
        find.textContaining('Foto KTP Anda kurang jelas'),
        findsNothing,
      );
    });
  });

  group('Dynamic KTP Live Tracking Tests', () {
    img.Image buildSyntheticKtpScene({
      int frameW = 320,
      int frameH = 202,
      double cx = 160,
      double cy = 101,
      double cardW = 190,
      double cardH = 120,
      double angleDeg = 0.0,
      bool blankPaper = false,
      bool darkDeskOnly = false,
    }) {
      final frame = img.Image(width: frameW, height: frameH);
      // Dark wooden/matte desk background
      img.fill(frame, color: img.ColorRgb8(28, 30, 34));
      if (darkDeskOnly) {
        return frame;
      }

      final double rad = angleDeg * math.pi / 180.0;
      final double cosT = math.cos(rad);
      final double sinT = math.sin(rad);

      for (int y = 0; y < frameH; y++) {
        for (int x = 0; x < frameW; x++) {
          final double dx = x - cx;
          final double dy = y - cy;
          final double u = dx * cosT + dy * sinT;
          final double v = -dx * sinT + dy * cosT;
          if (u.abs() <= cardW / 2.0 && v.abs() <= cardH / 2.0) {
            final double nu = (u + cardW / 2.0) / cardW; // 0..1
            final double nv = (v + cardH / 2.0) / cardH; // 0..1
            if (blankPaper) {
              frame.setPixelRgba(x, y, 232, 232, 230, 255);
              continue;
            }
            // Cyan e-KTP plastic body
            int r = 162;
            int g = 212;
            int b = 232;
            // Red pasfoto on right
            if (nu >= 0.70 && nu <= 0.92 && nv >= 0.24 && nv <= 0.78) {
              r = 185;
              g = 42;
              b = 42;
            } else if (nv >= 0.14 && nv <= 0.22 && nu >= 0.18 && nu <= 0.82) {
              // Dark header text line
              r = 25;
              g = 32;
              b = 38;
            } else if (nu >= 0.08 &&
                nu <= 0.56 &&
                nv >= 0.30 &&
                nv <= 0.82 &&
                ((nv * 10).floor() % 2 == 0)) {
              // KTP field text strokes
              r = 28;
              g = 34;
              b = 42;
            }
            frame.setPixelRgba(x, y, r, g, b, 255);
          }
        }
      }
      return frame;
    }

    test('detectLiveCardQuad tracks centered, shifted, scaled, and tilted KTP',
        () {
      // 1. Centered upright card
      final centered = buildSyntheticKtpScene(
        cx: 160,
        cy: 101,
        cardW: 190,
        cardH: 120,
      );
      final resCenter = KtpVisualDetector.detectLiveCardQuad(centered);
      expect(resCenter, isNotNull);
      expect(resCenter!.corners.center.dx, closeTo(160, 10));
      expect(resCenter.corners.center.dy, closeTo(101, 10));
      expect(resCenter.corners.width, closeTo(190, 18));

      // 2. Shifted left & smaller (farther away)
      final shifted = buildSyntheticKtpScene(
        cx: 118,
        cy: 92,
        cardW: 144,
        cardH: 91,
      );
      final resShifted = KtpVisualDetector.detectLiveCardQuad(shifted);
      expect(resShifted, isNotNull);
      expect(resShifted!.corners.center.dx, closeTo(118, 12));
      expect(resShifted.corners.center.dy, closeTo(92, 12));

      // 3. Tilted 18 degrees
      final tilted = buildSyntheticKtpScene(
        cx: 164,
        cy: 104,
        cardW: 174,
        cardH: 110,
        angleDeg: 18.0,
      );
      final resTilted = KtpVisualDetector.detectLiveCardQuad(tilted);
      expect(resTilted, isNotNull);
      expect(resTilted!.corners.center.dx, closeTo(164, 14));
      expect(resTilted.corners.center.dy, closeTo(104, 14));
    });

    test('detectLiveCardQuad rejects dark desk and blank white non-KTP paper',
        () {
      final desk = buildSyntheticKtpScene(darkDeskOnly: true);
      expect(KtpVisualDetector.detectLiveCardQuad(desk), isNull);

      final blankSheet = buildSyntheticKtpScene(blankPaper: true);
      expect(KtpVisualDetector.detectLiveCardQuad(blankSheet), isNull);
    });

    test(
        'KtpPreviewViewportTransform maps portrait, landscape, and iOS correctly',
        () {
      const vfSize = Size(358, 226);

      // Android Portrait (1280x720 sensor rotated 90° -> 720x1280 upright)
      final androidPortrait = KtpPreviewViewportTransform.fromCamera(
        rawWidth: 1280,
        rawHeight: 720,
        viewfinderSize: vfSize,
        previewBoxSize: const Size(720, 1280),
        sensorOrientation: 90,
        deviceOrientation: DeviceOrientation.portraitUp,
        lensDirection: CameraLensDirection.back,
        isIos: false,
      );
      expect(androidPortrait.bufferRotationDeg, equals(90));
      expect(androidPortrait.uprightWidth, equals(720));
      expect(androidPortrait.uprightHeight, equals(1280));
      final Offset mappedCenter = androidPortrait.mapRoiPointToViewfinder(
        Offset(
          androidPortrait.targetWidth / 2.0,
          androidPortrait.targetHeight / 2.0,
        ),
      );
      expect(mappedCenter.dx, closeTo(vfSize.width / 2.0, 2.5));
      expect(mappedCenter.dy, closeTo(vfSize.height / 2.0, 2.5));

      // Portrait-locked UI with phone tilted sideways keeps portrait rotation
      final lockedPortraitUi = KtpPreviewViewportTransform.fromCamera(
        rawWidth: 1280,
        rawHeight: 720,
        viewfinderSize: vfSize,
        previewBoxSize: const Size(720, 1280),
        sensorOrientation: 90,
        deviceOrientation: DeviceOrientation.landscapeLeft,
        lensDirection: CameraLensDirection.back,
        isIos: false,
      );
      expect(lockedPortraitUi.bufferRotationDeg, equals(90));
      expect(lockedPortraitUi.uprightWidth, equals(720));

      // Landscape UI
      final androidLandscape = KtpPreviewViewportTransform.fromCamera(
        rawWidth: 1280,
        rawHeight: 720,
        viewfinderSize: vfSize,
        previewBoxSize: const Size(1280, 720),
        sensorOrientation: 90,
        deviceOrientation: DeviceOrientation.landscapeLeft,
        lensDirection: CameraLensDirection.back,
        isIos: false,
      );
      expect(androidLandscape.bufferRotationDeg, equals(0));
      expect(androidLandscape.uprightWidth, equals(1280));
      expect(androidLandscape.uprightHeight, equals(720));

      // iOS pre-oriented BGRA stream
      final iosPortrait = KtpPreviewViewportTransform.fromCamera(
        rawWidth: 720,
        rawHeight: 1280,
        viewfinderSize: vfSize,
        previewBoxSize: const Size(720, 1280),
        sensorOrientation: 90,
        deviceOrientation: DeviceOrientation.portraitUp,
        lensDirection: CameraLensDirection.back,
        isIos: true,
      );
      expect(iosPortrait.bufferRotationDeg, equals(0));
      expect(iosPortrait.uprightWidth, equals(720));
    });

    test(
        'KtpTrackingSmoother prevents diagonal flips, locks when stable, and clears on card loss',
        () {
      final smoother = KtpTrackingSmoother();
      const vf = Size(358, 226);
      final t0 = DateTime(2026, 12, 25, 12, 0, 0);

      expect(smoother.status, equals(KtpTrackingStatus.searching));

      // Frame 1..4 steady detections -> transitions tracking -> locked
      const quad = CardCorners(
        topLeft: Offset(40, 26),
        topRight: Offset(318, 26),
        bottomRight: Offset(318, 200),
        bottomLeft: Offset(40, 200),
      );

      for (int i = 0; i < 3; i++) {
        final r = smoother.update(
          detectedCorners: quad,
          confidence: 0.90,
          viewfinderSize: vf,
          timestamp: t0.add(Duration(milliseconds: 110 * i)),
        );
        expect(r.status, equals(KtpTrackingStatus.tracking));
      }

      // 4th steady frame -> locked
      // Also verify vertex-order flip (rotated 180 deg array) doesn't cross diagonals
      const flippedOrderQuad = CardCorners(
        topLeft: Offset(318, 200),
        topRight: Offset(40, 200),
        bottomRight: Offset(40, 26),
        bottomLeft: Offset(318, 26),
      );
      final rLocked = smoother.update(
        detectedCorners: flippedOrderQuad,
        confidence: 0.91,
        viewfinderSize: vf,
        timestamp: t0.add(const Duration(milliseconds: 330)),
      );
      expect(rLocked.status, equals(KtpTrackingStatus.locked));
      expect(rLocked.corners!.topLeft.dx, closeTo(40, 1.0));
      expect(rLocked.corners!.topLeft.dy, closeTo(26, 1.0));

      // Card exits frame -> single miss drops lock, 3 misses return to searching
      final miss1 = smoother.update(
        detectedCorners: null,
        confidence: 0.0,
        viewfinderSize: vf,
        timestamp: t0.add(const Duration(milliseconds: 440)),
      );
      expect(miss1.status, equals(KtpTrackingStatus.tracking));

      smoother.update(
        detectedCorners: null,
        confidence: 0.0,
        viewfinderSize: vf,
        timestamp: t0.add(const Duration(milliseconds: 550)),
      );
      final miss3 = smoother.update(
        detectedCorners: null,
        confidence: 0.0,
        viewfinderSize: vf,
        timestamp: t0.add(const Duration(milliseconds: 660)),
      );
      expect(miss3.status, equals(KtpTrackingStatus.searching));
      expect(miss3.corners, isNull);
    });

    test(
        'SmartDocumentWatermarkPainter triggers repaint on tracked quad changes',
        () {
      final p1 = SmartDocumentWatermarkPainter(
        documentType: SmartDocumentType.ktp,
        laserProgress: 0.5,
      );
      final p2 = SmartDocumentWatermarkPainter(
        documentType: SmartDocumentType.ktp,
        laserProgress: 0.5,
        trackingStatus: KtpTrackingStatus.tracking,
        trackedCorners: const CardCorners(
          topLeft: Offset(20, 20),
          topRight: Offset(300, 20),
          bottomRight: Offset(300, 195),
          bottomLeft: Offset(20, 195),
        ),
      );
      expect(p2.shouldRepaint(p1), isTrue);
    });

    testWidgets(
        'KtpTrackingStatusBadge renders only when locked and hides during searching/tracking',
        (tester) async {
      Widget buildBadge(KtpTrackingStatus status) {
        return MaterialApp(
          home: Scaffold(
            body: KtpTrackingStatusBadge(status: status),
          ),
        );
      }

      await tester.pumpWidget(buildBadge(KtpTrackingStatus.searching));
      expect(find.text('Posisi KTP Stabil'), findsNothing);

      await tester.pumpWidget(buildBadge(KtpTrackingStatus.tracking));
      expect(find.text('Posisi KTP Stabil'), findsNothing);

      await tester.pumpWidget(buildBadge(KtpTrackingStatus.locked));
      expect(find.text('Posisi KTP Stabil'), findsOneWidget);
    });
  });
}
