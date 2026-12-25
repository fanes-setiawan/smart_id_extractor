import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import 'ktp_visual_detector.dart';
import 'utils.dart';

/// Real-time visual tracking state for the KTP viewfinder overlay.
enum KtpTrackingStatus {
  /// No plausible KTP card detected; overlay shows static guide brackets.
  searching,

  /// KTP quadrilateral detected and actively following card motion.
  tracking,

  /// KTP quadrilateral stabilized across consecutive frames.
  locked,
}

/// Immutable snapshot of the live KTP tracking state exposed to the UI.
@immutable
class KtpTrackingSnapshot {
  final KtpTrackingStatus status;
  final CardCorners? corners;
  final double confidence;
  final int stableFrames;
  final int lastLatencyMs;
  final double trackingFps;

  const KtpTrackingSnapshot({
    required this.status,
    this.corners,
    this.confidence = 0.0,
    this.stableFrames = 0,
    this.lastLatencyMs = 0,
    this.trackingFps = 0.0,
  });

  static const KtpTrackingSnapshot empty = KtpTrackingSnapshot(
    status: KtpTrackingStatus.searching,
  );
}

/// Maps between raw [CameraImage] sensor pixels, upright preview pixels,
/// the `BoxFit.cover` cropped ROI, and Flutter viewfinder widget coordinates.
class KtpPreviewViewportTransform {
  final int rawWidth;
  final int rawHeight;
  final int bufferRotationDeg;
  final bool mirrorHorizontal;
  final int uprightWidth;
  final int uprightHeight;
  final Size viewfinderSize;
  final double scale;
  final double cropOffsetX;
  final double cropOffsetY;
  final double roiLeft;
  final double roiTop;
  final double roiWidth;
  final double roiHeight;
  final int targetWidth;
  final int targetHeight;

  const KtpPreviewViewportTransform._({
    required this.rawWidth,
    required this.rawHeight,
    required this.bufferRotationDeg,
    required this.mirrorHorizontal,
    required this.uprightWidth,
    required this.uprightHeight,
    required this.viewfinderSize,
    required this.scale,
    required this.cropOffsetX,
    required this.cropOffsetY,
    required this.roiLeft,
    required this.roiTop,
    required this.roiWidth,
    required this.roiHeight,
    required this.targetWidth,
    required this.targetHeight,
  });

  /// Builds a coordinate transform matching [CameraPreview] inside
  /// `FittedBox(fit: BoxFit.cover)`.
  factory KtpPreviewViewportTransform.fromCamera({
    required int rawWidth,
    required int rawHeight,
    required Size viewfinderSize,
    required Size previewBoxSize,
    required int sensorOrientation,
    required DeviceOrientation deviceOrientation,
    required CameraLensDirection lensDirection,
    bool isIos = false,
    double bleedFraction = 0.08,
    int maxTargetDim = 320,
  }) {
    final bool boxPortrait = previewBoxSize.width <= previewBoxSize.height;
    final DeviceOrientation uiMatchedOrientation;
    if (boxPortrait &&
        (deviceOrientation == DeviceOrientation.landscapeLeft ||
            deviceOrientation == DeviceOrientation.landscapeRight)) {
      uiMatchedOrientation = DeviceOrientation.portraitUp;
    } else if (!boxPortrait &&
        (deviceOrientation == DeviceOrientation.portraitUp ||
            deviceOrientation == DeviceOrientation.portraitDown)) {
      uiMatchedOrientation = DeviceOrientation.landscapeLeft;
    } else {
      uiMatchedOrientation = deviceOrientation;
    }

    final int deviceDeg = _deviceOrientationDegrees(uiMatchedOrientation);
    final bool isFront = lensDirection == CameraLensDirection.front;

    int bufferRotationDeg;
    if (isIos) {
      final bool rawPortrait = rawWidth < rawHeight;
      if (rawPortrait == boxPortrait) {
        bufferRotationDeg = 0;
      } else {
        bufferRotationDeg = _androidBufferRotation(
          sensorOrientation: sensorOrientation,
          deviceDeg: deviceDeg,
          isFront: isFront,
        );
      }
    } else {
      bufferRotationDeg = _androidBufferRotation(
        sensorOrientation: sensorOrientation,
        deviceDeg: deviceDeg,
        isFront: isFront,
      );
    }

    final bool swapDims = bufferRotationDeg == 90 || bufferRotationDeg == 270;
    final int uprightWidth = swapDims ? rawHeight : rawWidth;
    final int uprightHeight = swapDims ? rawWidth : rawHeight;

    final double safeVfW = max(1.0, viewfinderSize.width);
    final double safeVfH = max(1.0, viewfinderSize.height);
    final double scale = max(
      safeVfW / uprightWidth.toDouble(),
      safeVfH / uprightHeight.toDouble(),
    );

    final double displayedW = uprightWidth * scale;
    final double displayedH = uprightHeight * scale;
    final double cropOffsetX = (displayedW - safeVfW) / 2.0;
    final double cropOffsetY = (displayedH - safeVfH) / 2.0;

    final double visLeft = cropOffsetX / scale;
    final double visTop = cropOffsetY / scale;
    final double visW = safeVfW / scale;
    final double visH = safeVfH / scale;

    final double bleedX = visW * bleedFraction;
    final double bleedY = visH * bleedFraction;

    final double roiLeft = (visLeft - bleedX).clamp(0.0, uprightWidth - 1.0);
    final double roiTop = (visTop - bleedY).clamp(0.0, uprightHeight - 1.0);
    final double roiRight =
        (visLeft + visW + bleedX).clamp(roiLeft + 1.0, uprightWidth.toDouble());
    final double roiBottom =
        (visTop + visH + bleedY).clamp(roiTop + 1.0, uprightHeight.toDouble());

    final double roiWidth = max(1.0, roiRight - roiLeft);
    final double roiHeight = max(1.0, roiBottom - roiTop);

    final double downScale = maxTargetDim / max(roiWidth, roiHeight);
    final int targetWidth =
        (downScale < 1.0 ? (roiWidth * downScale).round() : roiWidth.round())
            .clamp(64, maxTargetDim);
    final int targetHeight =
        (downScale < 1.0 ? (roiHeight * downScale).round() : roiHeight.round())
            .clamp(64, maxTargetDim);

    return KtpPreviewViewportTransform._(
      rawWidth: rawWidth,
      rawHeight: rawHeight,
      bufferRotationDeg: bufferRotationDeg,
      mirrorHorizontal: isFront,
      uprightWidth: uprightWidth,
      uprightHeight: uprightHeight,
      viewfinderSize: Size(safeVfW, safeVfH),
      scale: scale,
      cropOffsetX: cropOffsetX,
      cropOffsetY: cropOffsetY,
      roiLeft: roiLeft,
      roiTop: roiTop,
      roiWidth: roiWidth,
      roiHeight: roiHeight,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
  }

  static int _deviceOrientationDegrees(DeviceOrientation orientation) {
    switch (orientation) {
      case DeviceOrientation.portraitUp:
        return 0;
      case DeviceOrientation.landscapeLeft:
        return 90;
      case DeviceOrientation.portraitDown:
        return 180;
      case DeviceOrientation.landscapeRight:
        return 270;
    }
  }

  static int _androidBufferRotation({
    required int sensorOrientation,
    required int deviceDeg,
    required bool isFront,
  }) {
    if (isFront) {
      return (sensorOrientation + deviceDeg) % 360;
    }
    return (sensorOrientation - deviceDeg + 360) % 360;
  }

  /// Maps an upright preview coordinate `(upX, upY)` back to raw sensor
  /// buffer coordinates `(rawX, rawY)`.
  (int rawX, int rawY) uprightToRaw(double upX, double upY) {
    final double unmirroredX =
        mirrorHorizontal ? (uprightWidth - 1.0 - upX) : upX;

    double rx;
    double ry;
    switch (bufferRotationDeg) {
      case 90:
        rx = upY;
        ry = rawHeight - 1.0 - unmirroredX;
        break;
      case 180:
        rx = rawWidth - 1.0 - unmirroredX;
        ry = rawHeight - 1.0 - upY;
        break;
      case 270:
        rx = rawWidth - 1.0 - upY;
        ry = unmirroredX;
        break;
      default:
        rx = unmirroredX;
        ry = upY;
        break;
    }
    return (
      rx.round().clamp(0, rawWidth - 1),
      ry.round().clamp(0, rawHeight - 1),
    );
  }

  /// Maps a corner point from ROI pixels `[0..targetWidth] x [0..targetHeight]`
  /// into viewfinder widget coordinates `[0..viewfinderSize.width] x [0..viewfinderSize.height]`.
  Offset mapRoiPointToViewfinder(Offset roiPt) {
    final double upX = roiLeft + roiPt.dx * (roiWidth / targetWidth);
    final double upY = roiTop + roiPt.dy * (roiHeight / targetHeight);
    return Offset(
      upX * scale - cropOffsetX,
      upY * scale - cropOffsetY,
    );
  }

  /// Maps all 4 corners from ROI pixels into viewfinder widget coordinates.
  CardCorners mapRoiCornersToViewfinder(CardCorners roiCorners) {
    return CardCorners(
      topLeft: mapRoiPointToViewfinder(roiCorners.topLeft),
      topRight: mapRoiPointToViewfinder(roiCorners.topRight),
      bottomRight: mapRoiPointToViewfinder(roiCorners.bottomRight),
      bottomLeft: mapRoiPointToViewfinder(roiCorners.bottomLeft),
    );
  }

  /// Samples only the visible viewfinder ROI (plus bleed) directly into a
  /// compact RGB byte buffer (`targetWidth * targetHeight * 3`).
  Uint8List? extractRgbRoiFromCameraImage(CameraImage image) {
    if (image.planes.isEmpty ||
        image.width != rawWidth ||
        image.height != rawHeight) {
      return null;
    }

    final Uint8List out = Uint8List(targetWidth * targetHeight * 3);
    final double stepX = roiWidth / targetWidth;
    final double stepY = roiHeight / targetHeight;

    final bool isBgra = image.format.group == ImageFormatGroup.bgra8888 ||
        (image.planes.length == 1 &&
            image.planes[0].bytes.length >= rawWidth * rawHeight * 4);

    if (isBgra) {
      final Uint8List bytes = image.planes[0].bytes;
      final int rowStride = image.planes[0].bytesPerRow;
      int dst = 0;
      for (int y = 0; y < targetHeight; y++) {
        final double upY = roiTop + (y + 0.5) * stepY;
        for (int x = 0; x < targetWidth; x++) {
          final double upX = roiLeft + (x + 0.5) * stepX;
          final (int rx, int ry) = uprightToRaw(upX, upY);
          final int idx = ry * rowStride + rx * 4;
          out[dst++] = bytes[idx + 2];
          out[dst++] = bytes[idx + 1];
          out[dst++] = bytes[idx];
        }
      }
      return out;
    }

    // Android NV21 / YUV420_888
    final Uint8List yBytes = image.planes[0].bytes;
    final int yStride = image.planes[0].bytesPerRow;

    if (image.planes.length == 1) {
      // Packed single-plane NV21 (Y followed by interleaved VU)
      final int uvBase = rawHeight * yStride;
      if (yBytes.length < uvBase + (rawHeight >> 1) * yStride) {
        return null;
      }
      int dst = 0;
      for (int y = 0; y < targetHeight; y++) {
        final double upY = roiTop + (y + 0.5) * stepY;
        for (int x = 0; x < targetWidth; x++) {
          final double upX = roiLeft + (x + 0.5) * stepX;
          final (int rx, int ry) = uprightToRaw(upX, upY);
          final int yVal = yBytes[ry * yStride + rx] & 0xFF;
          final int uvIdx = uvBase + (ry >> 1) * yStride + (rx & ~1);
          final int vVal = yBytes[uvIdx] & 0xFF;
          final int uVal = yBytes[uvIdx + 1] & 0xFF;
          _writeYuvToRgb(out, dst, yVal, uVal, vVal);
          dst += 3;
        }
      }
      return out;
    }

    if (image.planes.length == 2) {
      // Split NV21 (plane 0 = Y, plane 1 = interleaved VU)
      final Uint8List vuBytes = image.planes[1].bytes;
      final int vuStride = image.planes[1].bytesPerRow;
      final int vuPixelStride = image.planes[1].bytesPerPixel ?? 2;
      int dst = 0;
      for (int y = 0; y < targetHeight; y++) {
        final double upY = roiTop + (y + 0.5) * stepY;
        for (int x = 0; x < targetWidth; x++) {
          final double upX = roiLeft + (x + 0.5) * stepX;
          final (int rx, int ry) = uprightToRaw(upX, upY);
          final int yVal = yBytes[ry * yStride + rx] & 0xFF;
          final int vuIdx = (ry >> 1) * vuStride + (rx >> 1) * vuPixelStride;
          final int vVal = vuBytes[vuIdx] & 0xFF;
          final int uVal = vuBytes[vuIdx + 1] & 0xFF;
          _writeYuvToRgb(out, dst, yVal, uVal, vVal);
          dst += 3;
        }
      }
      return out;
    }

    // Standard 3-plane YUV_420_888
    final Uint8List uBytes = image.planes[1].bytes;
    final Uint8List vBytes = image.planes[2].bytes;
    final int uStride = image.planes[1].bytesPerRow;
    final int vStride = image.planes[2].bytesPerRow;
    final int uPixelStride = image.planes[1].bytesPerPixel ?? 1;
    final int vPixelStride = image.planes[2].bytesPerPixel ?? 1;

    int dst = 0;
    for (int y = 0; y < targetHeight; y++) {
      final double upY = roiTop + (y + 0.5) * stepY;
      for (int x = 0; x < targetWidth; x++) {
        final double upX = roiLeft + (x + 0.5) * stepX;
        final (int rx, int ry) = uprightToRaw(upX, upY);
        final int yVal = yBytes[ry * yStride + rx] & 0xFF;
        final int uVal =
            uBytes[(ry >> 1) * uStride + (rx >> 1) * uPixelStride] & 0xFF;
        final int vVal =
            vBytes[(ry >> 1) * vStride + (rx >> 1) * vPixelStride] & 0xFF;
        _writeYuvToRgb(out, dst, yVal, uVal, vVal);
        dst += 3;
      }
    }
    return out;
  }

  static void _writeYuvToRgb(
    Uint8List out,
    int dst,
    int y,
    int u,
    int v,
  ) {
    final int c = y - 16;
    final int d = u - 128;
    final int e = v - 128;
    final int base = 298 * c + 128;
    out[dst] = ((base + 409 * e) >> 8).clamp(0, 255);
    out[dst + 1] = ((base - 100 * d - 208 * e) >> 8).clamp(0, 255);
    out[dst + 2] = ((base + 516 * d) >> 8).clamp(0, 255);
  }
}

/// Stateful temporal smoother, canonicalizer, and stability tracker for KTP quads.
class KtpTrackingSmoother {
  final int maxConsecutiveMisses;
  final Duration maxHoldDuration;
  final int framesToLock;
  final double lockConfidenceThreshold;

  CardCorners? _smoothedCorners;
  double _confidence = 0.0;
  int _stableFrames = 0;
  int _missCount = 0;
  DateTime? _lastHitAt;
  KtpTrackingStatus _status = KtpTrackingStatus.searching;

  KtpTrackingSmoother({
    this.maxConsecutiveMisses = 3,
    this.maxHoldDuration = const Duration(milliseconds: 380),
    this.framesToLock = 4,
    this.lockConfidenceThreshold = 0.72,
  });

  KtpTrackingStatus get status => _status;
  CardCorners? get currentCorners => _smoothedCorners;
  double get confidence => _confidence;
  int get stableFrames => _stableFrames;

  void reset() {
    _smoothedCorners = null;
    _confidence = 0.0;
    _stableFrames = 0;
    _missCount = 0;
    _lastHitAt = null;
    _status = KtpTrackingStatus.searching;
  }

  /// Feeds a single detection result (or `null` on miss) and returns the
  /// smoothed state.
  ({
    KtpTrackingStatus status,
    CardCorners? corners,
    double confidence,
    int stableFrames,
  }) update({
    required CardCorners? detectedCorners,
    required double confidence,
    required Size viewfinderSize,
    required DateTime timestamp,
  }) {
    final bool plausible = detectedCorners != null &&
        _isPlausibleInViewfinder(detectedCorners, viewfinderSize);

    if (!plausible) {
      _missCount++;
      final bool expiredByTime = _lastHitAt == null ||
          timestamp.difference(_lastHitAt!) > maxHoldDuration;
      if (_missCount >= maxConsecutiveMisses || expiredByTime) {
        reset();
      } else {
        // Hold briefly through 1-2 dropped frames, but drop locked badge immediately.
        _stableFrames = 0;
        if (_status == KtpTrackingStatus.locked) {
          _status = KtpTrackingStatus.tracking;
        }
      }
      return (
        status: _status,
        corners: _smoothedCorners,
        confidence: _confidence,
        stableFrames: _stableFrames,
      );
    }

    _missCount = 0;
    _lastHitAt = timestamp;
    _confidence = confidence;

    final CardCorners aligned =
        canonicalizeCorners(_smoothedCorners, detectedCorners);
    final double vfW = max(1.0, viewfinderSize.width);

    if (_smoothedCorners == null) {
      _smoothedCorners = aligned;
      _stableFrames = 1;
      _status = KtpTrackingStatus.tracking;
    } else {
      final CardCorners prev = _smoothedCorners!;
      final double maxDelta = max(
        max(
          (aligned.topLeft - prev.topLeft).distance,
          (aligned.topRight - prev.topRight).distance,
        ),
        max(
          (aligned.bottomRight - prev.bottomRight).distance,
          (aligned.bottomLeft - prev.bottomLeft).distance,
        ),
      );
      final double relDelta = maxDelta / vfW;

      final double alpha;
      if (relDelta < 0.008) {
        alpha = 0.22;
      } else if (relDelta < 0.04) {
        alpha = 0.44;
      } else {
        alpha = 0.72;
      }

      _smoothedCorners = CardCorners.lerp(prev, aligned, alpha);

      final bool sizeAndPosStable = relDelta < 0.045 &&
          confidence >= lockConfidenceThreshold &&
          _smoothedCorners!.width >= vfW * 0.40;
      if (sizeAndPosStable) {
        _stableFrames = min(_stableFrames + 1, 12);
      } else if (relDelta >= 0.09) {
        _stableFrames = 0;
      } else {
        _stableFrames = max(0, _stableFrames - 1);
      }

      _status = _stableFrames >= framesToLock
          ? KtpTrackingStatus.locked
          : KtpTrackingStatus.tracking;
    }

    return (
      status: _status,
      corners: _smoothedCorners,
      confidence: _confidence,
      stableFrames: _stableFrames,
    );
  }

  static bool _isPlausibleInViewfinder(CardCorners c, Size vf) {
    if (vf.width <= 0 || vf.height <= 0) return false;
    final Offset center = c.center;
    if (center.dx < -vf.width * 0.08 ||
        center.dx > vf.width * 1.08 ||
        center.dy < -vf.height * 0.08 ||
        center.dy > vf.height * 1.08) {
      return false;
    }
    return c.width >= vf.width * 0.24 && c.height >= vf.height * 0.22;
  }

  /// Aligns polygon vertices to match [prev] (preventing diagonal crossing when
  /// PCA angle flips 180°) or selects canonical top-left-first ordering.
  static CardCorners canonicalizeCorners(CardCorners? prev, CardCorners next) {
    final List<Offset> ring = [
      next.topLeft,
      next.topRight,
      next.bottomRight,
      next.bottomLeft,
    ];
    final List<Offset> reversed = [
      next.topLeft,
      next.bottomLeft,
      next.bottomRight,
      next.topRight,
    ];

    final List<CardCorners> candidates = <CardCorners>[];
    for (final seq in [ring, reversed]) {
      for (int shift = 0; shift < 4; shift++) {
        candidates.add(
          CardCorners(
            topLeft: seq[shift],
            topRight: seq[(shift + 1) % 4],
            bottomRight: seq[(shift + 2) % 4],
            bottomLeft: seq[(shift + 3) % 4],
          ),
        );
      }
    }

    if (prev != null) {
      CardCorners best = candidates.first;
      double bestCost = double.infinity;
      for (final cand in candidates) {
        final double cost = _cornerSqDist(prev.topLeft, cand.topLeft) +
            _cornerSqDist(prev.topRight, cand.topRight) +
            _cornerSqDist(prev.bottomRight, cand.bottomRight) +
            _cornerSqDist(prev.bottomLeft, cand.bottomLeft);
        if (cost < bestCost) {
          bestCost = cost;
          best = cand;
        }
      }
      return best;
    }

    // Without prior frame: pick CW order with topmost horizontal edge on top
    CardCorners best = candidates.first;
    double bestScore = double.infinity;
    for (final cand in candidates) {
      // Check CW winding in screen coords (positive shoelace area)
      final double signedArea = _signedQuadArea(cand);
      if (signedArea <= 0) continue;
      final double topY = cand.topLeft.dy + cand.topRight.dy;
      final double horizBonus =
          cand.topLeft.dx < cand.topRight.dx ? 0.0 : 10000.0;
      final double score = topY + horizBonus;
      if (score < bestScore) {
        bestScore = score;
        best = cand;
      }
    }
    return best;
  }

  static double _cornerSqDist(Offset a, Offset b) {
    final double dx = a.dx - b.dx;
    final double dy = a.dy - b.dy;
    return dx * dx + dy * dy;
  }

  static double _signedQuadArea(CardCorners c) {
    final pts = [c.topLeft, c.topRight, c.bottomRight, c.bottomLeft];
    double sum = 0.0;
    for (int i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += (a.dx * b.dy) - (b.dx * a.dy);
    }
    return sum;
  }
}

/// Manages throttled, single-flight, off-UI-thread KTP quadrilateral tracking
/// over a live [CameraController] stream.
class KtpLiveTracker {
  final Duration minInterval;
  final Duration interpolationDuration;
  final KtpTrackingSmoother _smoother;

  final ValueNotifier<KtpTrackingSnapshot> snapshotNotifier =
      ValueNotifier<KtpTrackingSnapshot>(KtpTrackingSnapshot.empty);

  bool _isProcessingFrame = false;
  bool _isDisposed = false;
  int _sessionEpoch = 0;
  DateTime _lastProcessedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastLogAt = DateTime.fromMillisecondsSinceEpoch(0);

  CardCorners? _animFrom;
  CardCorners? _animTo;
  DateTime _animStart = DateTime.fromMillisecondsSinceEpoch(0);

  // Rolling FPS tracking over processed detection cycles
  final List<DateTime> _recentCycleTimes = <DateTime>[];

  // Persistent background isolate to avoid per-frame Isolate.run spawn overhead
  Isolate? _workerIsolate;
  SendPort? _workerSendPort;
  ReceivePort? _workerReceivePort;
  int _nextRequestId = 0;
  int _inFlightRequestId = -1;
  Completer<_RawQuadResult?>? _inFlightCompleter;
  Future<void>? _workerInitFuture;

  KtpLiveTracker({
    this.minInterval = const Duration(milliseconds: 135),
    this.interpolationDuration = const Duration(milliseconds: 140),
    KtpTrackingSmoother? smoother,
  }) : _smoother = smoother ?? KtpTrackingSmoother();

  KtpTrackingSnapshot get snapshot => snapshotNotifier.value;
  ValueListenable<KtpTrackingSnapshot> get listenable => snapshotNotifier;

  /// Smoothly interpolated corners for 60 FPS [CustomPainter] rendering.
  CardCorners? interpolatedCorners({DateTime? now}) {
    final KtpTrackingSnapshot snap = snapshotNotifier.value;
    if (snap.status == KtpTrackingStatus.searching || snap.corners == null) {
      return null;
    }
    final CardCorners? from = _animFrom;
    final CardCorners? to = _animTo;
    if (from == null || to == null) {
      return snap.corners;
    }
    final DateTime tNow = now ?? DateTime.now();
    final double rawT = (tNow.difference(_animStart).inMicroseconds /
            max(1, interpolationDuration.inMicroseconds))
        .clamp(0.0, 1.0);
    final double easedT = Curves.easeOutCubic.transform(rawT);
    return CardCorners.lerp(from, to, easedT);
  }

  /// Resets tracking and invalidates any in-flight isolate detection.
  void reset() {
    _sessionEpoch++;
    _isProcessingFrame = false;
    _inFlightRequestId = -1;
    if (_inFlightCompleter != null && !_inFlightCompleter!.isCompleted) {
      _inFlightCompleter!.complete(null);
    }
    _inFlightCompleter = null;
    _smoother.reset();
    _animFrom = null;
    _animTo = null;
    _recentCycleTimes.clear();
    if (!_isDisposed && snapshotNotifier.value != KtpTrackingSnapshot.empty) {
      snapshotNotifier.value = KtpTrackingSnapshot.empty;
    }
  }

  void dispose() {
    _isDisposed = true;
    _sessionEpoch++;
    _inFlightCompleter?.complete(null);
    _inFlightCompleter = null;
    try {
      _workerSendPort?.send(null);
    } catch (_) {}
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
    _workerSendPort = null;
    _workerReceivePort?.close();
    _workerReceivePort = null;
    snapshotNotifier.dispose();
  }

  Future<void> _ensureWorkerStarted() {
    if (_workerSendPort != null) return Future<void>.value();
    if (_workerInitFuture != null) return _workerInitFuture!;

    final Completer<void> initCompleter = Completer<void>();
    _workerInitFuture = initCompleter.future;

    final ReceivePort receivePort = ReceivePort();
    _workerReceivePort = receivePort;

    receivePort.listen((dynamic message) {
      if (message is SendPort) {
        _workerSendPort = message;
        if (!initCompleter.isCompleted) {
          initCompleter.complete();
        }
        return;
      }
      if (message is (int, _RawQuadResult?)) {
        final (int reqId, _RawQuadResult? payload) = message;
        if (reqId == _inFlightRequestId) {
          final completer = _inFlightCompleter;
          _inFlightCompleter = null;
          if (completer != null && !completer.isCompleted) {
            completer.complete(payload);
          }
        }
      }
    });

    Isolate.spawn(_workerMain, receivePort.sendPort).then((iso) {
      if (_isDisposed) {
        iso.kill(priority: Isolate.immediate);
        receivePort.close();
        if (!initCompleter.isCompleted) {
          initCompleter.complete();
        }
        return;
      }
      _workerIsolate = iso;
    }).catchError((Object _) {
      if (!initCompleter.isCompleted) {
        initCompleter.complete();
      }
    });

    return _workerInitFuture!;
  }

  Future<_RawQuadResult?> _runWorkerDetection(
    Uint8List rgbBytes,
    int width,
    int height,
  ) async {
    await _ensureWorkerStarted();
    final SendPort? port = _workerSendPort;
    if (_isDisposed || port == null) return null;

    final int reqId = ++_nextRequestId;
    _inFlightRequestId = reqId;
    final completer = Completer<_RawQuadResult?>();
    _inFlightCompleter = completer;
    port.send((
      reqId,
      TransferableTypedData.fromList(<Uint8List>[rgbBytes]),
      width,
      height,
    ));
    return completer.future;
  }

  /// Processes a single incoming [CameraImage] frame if throttle & concurrency
  /// gates allow.
  Future<void> processFrame({
    required CameraImage image,
    required CameraDescription camera,
    required DeviceOrientation deviceOrientation,
    required Size viewfinderSize,
    required Size previewBoxSize,
  }) async {
    if (_isDisposed || _isProcessingFrame) return;

    final DateTime now = DateTime.now();
    if (now.difference(_lastProcessedAt) < minInterval) {
      return;
    }

    _isProcessingFrame = true;
    _lastProcessedAt = now;
    final int activeEpoch = _sessionEpoch;
    final Stopwatch sw = Stopwatch()..start();

    try {
      final transform = KtpPreviewViewportTransform.fromCamera(
        rawWidth: image.width,
        rawHeight: image.height,
        viewfinderSize: viewfinderSize,
        previewBoxSize: previewBoxSize,
        sensorOrientation: camera.sensorOrientation,
        deviceOrientation: deviceOrientation,
        lensDirection: camera.lensDirection,
        isIos: Platform.isIOS,
      );

      final Uint8List? rgbBytes = transform.extractRgbRoiFromCameraImage(image);
      if (rgbBytes == null) {
        return;
      }

      final int roiW = transform.targetWidth;
      final int roiH = transform.targetHeight;
      final _RawQuadResult? detected = await _runWorkerDetection(
        rgbBytes,
        roiW,
        roiH,
      );

      if (_isDisposed || activeEpoch != _sessionEpoch) {
        return;
      }

      final CardCorners? screenCorners = detected == null
          ? null
          : transform.mapRoiCornersToViewfinder(
              CardCorners(
                topLeft: Offset(detected.$1, detected.$2),
                topRight: Offset(detected.$3, detected.$4),
                bottomRight: Offset(detected.$5, detected.$6),
                bottomLeft: Offset(detected.$7, detected.$8),
              ),
            );
      final double confidence = detected?.$9 ?? 0.0;

      final DateTime finishTime = DateTime.now();
      sw.stop();
      _recentCycleTimes.add(finishTime);
      while (_recentCycleTimes.length > 15 ||
          (_recentCycleTimes.isNotEmpty &&
              finishTime.difference(_recentCycleTimes.first).inMilliseconds >
                  1500)) {
        _recentCycleTimes.removeAt(0);
      }

      double fps = 0.0;
      if (_recentCycleTimes.length >= 2) {
        final int spanMs = max(
          1,
          finishTime.difference(_recentCycleTimes.first).inMilliseconds,
        );
        fps = ((_recentCycleTimes.length - 1) * 1000.0) / spanMs;
      }

      final updated = _smoother.update(
        detectedCorners: screenCorners,
        confidence: confidence,
        viewfinderSize: viewfinderSize,
        timestamp: finishTime,
      );

      if (updated.corners == null) {
        _animFrom = null;
        _animTo = null;
      } else {
        final CardCorners currentDisplay =
            interpolatedCorners(now: finishTime) ?? updated.corners!;
        _animFrom = currentDisplay;
        _animTo = updated.corners!;
        _animStart = finishTime;
      }

      final nextSnap = KtpTrackingSnapshot(
        status: updated.status,
        corners: updated.corners,
        confidence: updated.confidence,
        stableFrames: updated.stableFrames,
        lastLatencyMs: sw.elapsedMilliseconds,
        trackingFps: fps,
      );
      snapshotNotifier.value = nextSnap;

      if (kDebugMode &&
          finishTime.difference(_lastLogAt).inMilliseconds >= 1500) {
        _lastLogAt = finishTime;
        debugPrint(
          '[KTP_TRACKING] status=${nextSnap.status.name} '
          'latency=${nextSnap.lastLatencyMs}ms '
          'fps=${nextSnap.trackingFps.toStringAsFixed(1)} '
          'conf=${nextSnap.confidence.toStringAsFixed(2)} '
          'stable=${nextSnap.stableFrames}',
        );
      }
    } finally {
      _isProcessingFrame = false;
    }
  }

  static void _workerMain(SendPort mainSendPort) {
    final ReceivePort workerPort = ReceivePort();
    mainSendPort.send(workerPort.sendPort);

    workerPort.listen((dynamic message) {
      if (message == null) {
        workerPort.close();
        return;
      }
      final req = message as (int, TransferableTypedData, int, int);
      final Uint8List rgbBytes = req.$2.materialize().asUint8List();
      final result = _detectQuadFromRgbBytes(rgbBytes, req.$3, req.$4);
      mainSendPort.send((req.$1, result));
    });
  }

  /// Isolate-safe entry point returning primitive corner coords + confidence.
  static _RawQuadResult? _detectQuadFromRgbBytes(
      Uint8List rgbBytes, int width, int height) {
    final img.Image frame = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: rgbBytes.buffer,
      numChannels: 3,
    );
    final res = KtpVisualDetector.detectLiveCardQuad(frame);
    if (res == null) return null;
    final c = res.corners;
    return (
      c.topLeft.dx,
      c.topLeft.dy,
      c.topRight.dx,
      c.topRight.dy,
      c.bottomRight.dx,
      c.bottomRight.dy,
      c.bottomLeft.dx,
      c.bottomLeft.dy,
      res.confidence,
    );
  }
}

typedef _RawQuadResult = (
  double,
  double,
  double,
  double,
  double,
  double,
  double,
  double,
  double,
);
