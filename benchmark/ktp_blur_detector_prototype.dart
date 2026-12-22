import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Isolated KTP Blur Detection prototype (outside `lib/`).
///
/// Downsamples the input image to ~240px width, converts to grayscale
/// luminance, and computes the Variance of Laplacian (VoL) to keep CPU and
/// memory usage minimal for Android 2 GB RAM devices.
///
/// NOTE: Thresholds below are provisional defaults and MUST be calibrated
/// against real sharp / slightly_blurry / blurry KTP captures on target
/// devices (starting with `vivo_1901`).
enum BlurCategory { sharp, slightlyBlurry, blurry }

class BlurEvaluation {
  final double laplacianVariance;
  final BlurCategory category;
  final int elapsedMs;
  final int? rssAfterKb;
  final int? vmHwmPeakKb;
  final int sampledWidth;
  final int sampledHeight;

  const BlurEvaluation({
    required this.laplacianVariance,
    required this.category,
    required this.elapsedMs,
    required this.rssAfterKb,
    required this.vmHwmPeakKb,
    required this.sampledWidth,
    required this.sampledHeight,
  });

  Map<String, dynamic> toJson() => {
        'laplacian_variance':
            double.parse(laplacianVariance.toStringAsFixed(2)),
        'category': category.name,
        'elapsed_ms': elapsedMs,
        'sampled_resolution': '${sampledWidth}x$sampledHeight',
        'rss_after_mb':
            rssAfterKb == null ? null : (rssAfterKb! / 1024).toStringAsFixed(1),
        'vmhwm_peak_mb': vmHwmPeakKb == null
            ? null
            : (vmHwmPeakKb! / 1024).toStringAsFixed(1),
      };
}

class KtpBlurDetectorPrototype {
  KtpBlurDetectorPrototype._();

  /// Provisional thresholds pending real-device calibration on `vivo_1901`.
  static const double defaultBlurryThreshold = 100.0;
  static const double defaultSharpThreshold = 300.0;

  static Future<BlurEvaluation?> evaluateFile(
    File imageFile, {
    int targetWidth = 240,
    double blurryThreshold = defaultBlurryThreshold,
    double sharpThreshold = defaultSharpThreshold,
  }) async {
    final sw = Stopwatch()..start();
    final decoded = await img.decodeImageFile(imageFile.absolute.path);
    if (decoded == null) return null;

    final resized = decoded.width > targetWidth
        ? img.copyResize(decoded, width: targetWidth)
        : decoded;

    final int w = resized.width;
    final int h = resized.height;
    final Float32List gray = Float32List(w * h);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = resized.getPixel(x, y);
        gray[y * w + x] = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      }
    }

    // 3x3 Laplacian kernel: [0, 1, 0; 1, -4, 1; 0, 1, 0]
    double sum = 0.0;
    double sumSq = 0.0;
    int count = 0;
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final double lap = gray[(y - 1) * w + x] +
            gray[(y + 1) * w + x] +
            gray[y * w + (x - 1)] +
            gray[y * w + (x + 1)] -
            4.0 * gray[y * w + x];
        sum += lap;
        sumSq += lap * lap;
        count++;
      }
    }

    final double variance =
        count > 0 ? (sumSq / count) - (sum / count) * (sum / count) : 0.0;
    sw.stop();

    final BlurCategory category = variance < blurryThreshold
        ? BlurCategory.blurry
        : (variance >= sharpThreshold
            ? BlurCategory.sharp
            : BlurCategory.slightlyBlurry);

    final mem = await _readProcStatus();
    return BlurEvaluation(
      laplacianVariance: variance,
      category: category,
      elapsedMs: sw.elapsedMilliseconds,
      rssAfterKb: mem['vmRssKb'],
      vmHwmPeakKb: mem['vmHwmKb'],
      sampledWidth: w,
      sampledHeight: h,
    );
  }

  static Future<Map<String, int?>> _readProcStatus() async {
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

  static int? _parseKb(String line) {
    final m = RegExp(r'(\d+)').firstMatch(line);
    return m == null ? null : int.tryParse(m.group(1)!);
  }
}
