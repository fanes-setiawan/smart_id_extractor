import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/ocr.dart';

/// Isolated KTP preprocessing benchmark harness.
///
/// Lives outside `lib/` so production pipeline, KtpModel, UI, and public API
/// remain completely untouched. Uses the shared `recognizeFile` OCR instance
/// for every candidate so OCR timing is comparable across scenarios.
///
/// Privacy: Logs only anonymized sample IDs, device metadata, and aggregate
/// metrics — never raw NIK, names, addresses, or other personal fields.
enum BenchmarkCandidate {
  baseline,
  candidateAGlareDiag,
  candidateBPerspective,
  candidateCPerspectiveMildContrast,
  candidateDPerspectiveMildSharpen,
}

class DeviceMetadata {
  final String os;
  final String osVersion;
  final String? deviceModel;
  final int? totalRamKb;
  final int? availableRamKbBefore;
  final String memorySourceNote;

  const DeviceMetadata({
    required this.os,
    required this.osVersion,
    required this.deviceModel,
    required this.totalRamKb,
    required this.availableRamKbBefore,
    required this.memorySourceNote,
  });

  static Future<DeviceMetadata> collect({String? deviceModelOverride}) async {
    int? totalKb;
    int? availKb;
    String note = 'Non-Android host: /proc/meminfo unavailable';
    if (Platform.isAndroid || Platform.isLinux) {
      try {
        final meminfo = await File('/proc/meminfo').readAsString();
        for (final line in meminfo.split('\n')) {
          if (line.startsWith('MemTotal:')) {
            totalKb = _parseKb(line);
          } else if (line.startsWith('MemAvailable:')) {
            availKb = _parseKb(line);
          }
        }
        note = 'RAM from /proc/meminfo. Java vs native heap split requires '
            'native Android Debug.MemoryInfo channel (not available in pure Dart).';
      } catch (_) {
        note = 'Failed to read /proc/meminfo';
      }
    }
    return DeviceMetadata(
      os: Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      deviceModel: deviceModelOverride,
      totalRamKb: totalKb,
      availableRamKbBefore: availKb,
      memorySourceNote: note,
    );
  }

  static int? _parseKb(String line) {
    final m = RegExp(r'(\d+)').firstMatch(line);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  Map<String, dynamic> toJson() => {
        'os': os,
        'os_version': osVersion,
        'device_model': deviceModel ?? 'unprovided',
        'total_ram_mb':
            totalRamKb == null ? null : (totalRamKb! / 1024).toStringAsFixed(1),
        'available_ram_mb_before': availKbToMb(availableRamKbBefore),
        'memory_source_note': memorySourceNote,
      };

  static String? availKbToMb(int? kb) =>
      kb == null ? null : (kb / 1024).toStringAsFixed(1);
}

class MemorySnapshot {
  final int? baselineRssKb;
  final int? rssAfterKb;
  final int? vmHwmPeakKb;
  final String source;

  const MemorySnapshot({
    required this.baselineRssKb,
    required this.rssAfterKb,
    required this.vmHwmPeakKb,
    required this.source,
  });

  static Future<Map<String, int?>> readProcStatus() async {
    if (!(Platform.isAndroid || Platform.isLinux)) {
      return {'vmRssKb': null, 'vmHwmKb': null};
    }
    try {
      final status = await File('/proc/self/status').readAsString();
      int? vmRss;
      int? vmHwm;
      for (final line in status.split('\n')) {
        if (line.startsWith('VmRSS:')) {
          vmRss = DeviceMetadata._parseKb(line);
        } else if (line.startsWith('VmHWM:')) {
          vmHwm = DeviceMetadata._parseKb(line);
        }
      }
      return {'vmRssKb': vmRss, 'vmHwmKb': vmHwm};
    } catch (_) {
      return {'vmRssKb': null, 'vmHwmKb': null};
    }
  }

  Map<String, dynamic> toJson() => {
        'baseline_rss_mb': DeviceMetadata.availKbToMb(baselineRssKb),
        'rss_after_mb': DeviceMetadata.availKbToMb(rssAfterKb),
        'peak_vmhwm_mb': DeviceMetadata.availKbToMb(vmHwmPeakKb),
        'memory_source': source,
      };
}

class GlareMetrics {
  final double clippedHighlightRatio;
  final bool hasLikelyGlare;

  const GlareMetrics({
    required this.clippedHighlightRatio,
    required this.hasLikelyGlare,
  });
}

class PerspectiveQualityMetrics {
  final bool? fourCornerGroundTruthValidated;
  final bool? cornerOrderValid;
  final double? warpedAspectRatio;
  final bool? aspectRatioPlausible;
  final double? edgeTextRetentionRatio;
  final bool? possibleEdgeClipping;
  final String statusNote;

  const PerspectiveQualityMetrics({
    required this.fourCornerGroundTruthValidated,
    required this.cornerOrderValid,
    required this.warpedAspectRatio,
    required this.aspectRatioPlausible,
    required this.edgeTextRetentionRatio,
    required this.possibleEdgeClipping,
    required this.statusNote,
  });

  Map<String, dynamic> toJson() => {
        'four_corner_gt_validated': fourCornerGroundTruthValidated,
        'corner_order_valid': cornerOrderValid,
        'warped_aspect_ratio': warpedAspectRatio == null
            ? null
            : double.parse(warpedAspectRatio!.toStringAsFixed(3)),
        'aspect_ratio_plausible': aspectRatioPlausible,
        'edge_text_retention_ratio': edgeTextRetentionRatio == null
            ? null
            : double.parse(edgeTextRetentionRatio!.toStringAsFixed(3)),
        'possible_edge_clipping': possibleEdgeClipping,
        'status_note': statusNote,
      };
}

class SampleResult {
  final String sampleId;
  final String condition;
  final BenchmarkCandidate candidate;
  final String imageResolution;
  final int fileSizeBytes;
  final bool detectionSuccess;
  final int preprocessMs;
  final int ocrMs;
  final int parseMs;
  final MemorySnapshot memory;
  final PerspectiveQualityMetrics perspectiveQuality;
  final GlareMetrics? glare;
  final Map<String, bool> fieldExactMatch;
  final double cer;
  final double wer;

  const SampleResult({
    required this.sampleId,
    required this.condition,
    required this.candidate,
    required this.imageResolution,
    required this.fileSizeBytes,
    required this.detectionSuccess,
    required this.preprocessMs,
    required this.ocrMs,
    required this.parseMs,
    required this.memory,
    required this.perspectiveQuality,
    required this.fieldExactMatch,
    required this.cer,
    required this.wer,
    this.glare,
  });

  Map<String, dynamic> toJson() => {
        'sample_id': sampleId,
        'condition': condition,
        'candidate': candidate.name,
        'image_resolution': imageResolution,
        'file_size_bytes': fileSizeBytes,
        'detection_success': detectionSuccess,
        'preprocess_ms': preprocessMs,
        'ocr_ms': ocrMs,
        'parse_ms': parseMs,
        'memory': memory.toJson(),
        'perspective_quality': perspectiveQuality.toJson(),
        if (glare != null)
          'glare_ratio':
              double.parse(glare!.clippedHighlightRatio.toStringAsFixed(4)),
        if (glare != null) 'glare_flag': glare!.hasLikelyGlare,
        'field_exact_match': fieldExactMatch,
        'cer': double.parse(cer.toStringAsFixed(4)),
        'wer': double.parse(wer.toStringAsFixed(4)),
      };
}

class KtpPreprocessingBenchmark {
  static const List<String> _evaluatedFields = [
    'nik',
    'name',
    'placeBirth',
    'birthDay',
    'gender',
    'address',
    'rt',
    'rw',
  ];

  /// Standard ID-1 KTP aspect ratio (85.60 mm / 53.98 mm).
  static const double _id1AspectRatio = 1.5858;

  /// Lightweight glare check on a downsampled copy (max width 240px) so it is
  /// cheap on Android 2 GB RAM devices.
  static Future<GlareMetrics?> analyzeGlare(File file) async {
    final decoded = await img.decodeImageFile(file.absolute.path);
    if (decoded == null) return null;
    final small =
        decoded.width > 240 ? img.copyResize(decoded, width: 240) : decoded;
    int clipped = 0;
    final int total = small.width * small.height;
    for (final pixel in small) {
      final double lum = 0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
      if (lum >= 245) clipped++;
    }
    final double ratio = total > 0 ? clipped / total : 0.0;
    return GlareMetrics(
      clippedHighlightRatio: ratio,
      hasLikelyGlare: ratio >= 0.08,
    );
  }

  /// Applies gentle contrast adjustment (no hard thresholding).
  static Future<File?> _applyMildContrast(File input) async {
    final decoded = await img.decodeImageFile(input.absolute.path);
    if (decoded == null) return null;
    final adjusted = img.adjustColor(decoded, contrast: 1.12);
    final outFile = File(
      '${input.parent.path}${Platform.pathSeparator}bench_c_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await outFile.writeAsBytes(img.encodeJpg(adjusted, quality: 92));
    return outFile;
  }

  /// Applies mild 3x3 sharpening kernel as a separate experiment.
  static Future<File?> _applyMildSharpen(File input) async {
    final decoded = await img.decodeImageFile(input.absolute.path);
    if (decoded == null) return null;
    final sharpened = img.convolution(
      decoded,
      filter: [
        0,
        -0.25,
        0,
        -0.25,
        2.0,
        -0.25,
        0,
        -0.25,
        0,
      ],
      div: 1,
      offset: 0,
    );
    final outFile = File(
      '${input.parent.path}${Platform.pathSeparator}bench_d_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await outFile.writeAsBytes(img.encodeJpg(sharpened, quality: 92));
    return outFile;
  }

  static Future<PerspectiveQualityMetrics> _evaluatePerspectiveQuality({
    required File? processed,
    required RecognizedText originalOcr,
    required RecognizedText processedOcr,
    required bool hasCornerGroundTruth,
  }) async {
    if (processed == null) {
      return PerspectiveQualityMetrics(
        fourCornerGroundTruthValidated: hasCornerGroundTruth ? false : null,
        cornerOrderValid: null,
        warpedAspectRatio: null,
        aspectRatioPlausible: false,
        edgeTextRetentionRatio: null,
        possibleEdgeClipping: null,
        statusNote: 'Crop/warp returned null (detection failed).',
      );
    }

    final decoded = await img.decodeImageFile(processed.absolute.path);
    final double? aspect = (decoded != null && decoded.height > 0)
        ? decoded.width / decoded.height
        : null;
    final bool? plausible = aspect == null
        ? null
        : (aspect >= _id1AspectRatio * 0.85 &&
            aspect <= _id1AspectRatio * 1.15);

    final Set<String> origTokens = _tokenizeForRetention(originalOcr.text);
    final Set<String> procTokens = _tokenizeForRetention(processedOcr.text);
    final double? retention = origTokens.isEmpty
        ? null
        : origTokens.intersection(procTokens).length / origTokens.length;
    final bool? clipping = retention == null ? null : retention < 0.85;

    return PerspectiveQualityMetrics(
      fourCornerGroundTruthValidated: hasCornerGroundTruth ? null : null,
      cornerOrderValid: null,
      warpedAspectRatio: aspect,
      aspectRatioPlausible: plausible,
      edgeTextRetentionRatio: retention,
      possibleEdgeClipping: clipping,
      statusNote: hasCornerGroundTruth
          ? 'Corner coordinate comparison requires exposing quad points from DocumentCropper.'
          : 'Unvalidated: no corner ground truth provided in dataset.',
    );
  }

  static Set<String> _tokenizeForRetention(String text) {
    return text
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toSet();
  }

  static Future<Map<String, dynamic>> runDataset({
    required Directory datasetDir,
    required File groundTruthFile,
    String? deviceModelOverride,
    List<BenchmarkCandidate> candidates = BenchmarkCandidate.values,
  }) async {
    final DeviceMetadata device =
        await DeviceMetadata.collect(deviceModelOverride: deviceModelOverride);
    final Map<String, dynamic> manifest =
        jsonDecode(await groundTruthFile.readAsString())
            as Map<String, dynamic>;
    final List<dynamic> samples = manifest['samples'] as List<dynamic>;
    final List<SampleResult> results = [];

    for (final rawSample in samples) {
      final sample = rawSample as Map<String, dynamic>;
      final String id = sample['id'] as String;
      final String condition = (sample['condition'] as String?) ?? 'unknown';
      final String relPath = sample['file'] as String;
      final Map<String, dynamic> gt =
          (sample['ground_truth'] as Map<String, dynamic>?) ?? {};
      final bool hasCornerGt = sample.containsKey('corners');
      final File imageFile =
          File('${datasetDir.path}${Platform.pathSeparator}$relPath');
      if (!await imageFile.exists()) continue;

      final int fileSizeBytes = await imageFile.length();
      final decodedOrig = await img.decodeImageFile(imageFile.absolute.path);
      final String resolution = decodedOrig == null
          ? 'unknown'
          : '${decodedOrig.width}x${decodedOrig.height}';

      // Shared OCR pass on original image for DocumentCropper perspective warp
      final RecognizedText originalOcr = await recognizeFile(imageFile);

      for (final candidate in candidates) {
        final memBefore = await MemorySnapshot.readProcStatus();
        File? processed;
        File? tempToDelete;
        GlareMetrics? glare;
        final preSw = Stopwatch()..start();

        switch (candidate) {
          case BenchmarkCandidate.baseline:
            processed = await KtpExtractor.cropImageForKtp(imageFile);
            break;
          case BenchmarkCandidate.candidateAGlareDiag:
            glare = await analyzeGlare(imageFile);
            processed = await KtpExtractor.cropImageForKtp(imageFile);
            break;
          case BenchmarkCandidate.candidateBPerspective:
            processed = await DocumentCropper.cropDocumentWithRecognizedText(
              imageFile,
              SmartDocumentType.ktp,
              originalOcr,
            );
            break;
          case BenchmarkCandidate.candidateCPerspectiveMildContrast:
            final warped = await DocumentCropper.cropDocumentWithRecognizedText(
              imageFile,
              SmartDocumentType.ktp,
              originalOcr,
            );
            if (warped != null) {
              tempToDelete = await _applyMildContrast(warped);
              processed = tempToDelete ?? warped;
            }
            break;
          case BenchmarkCandidate.candidateDPerspectiveMildSharpen:
            final warped = await DocumentCropper.cropDocumentWithRecognizedText(
              imageFile,
              SmartDocumentType.ktp,
              originalOcr,
            );
            if (warped != null) {
              tempToDelete = await _applyMildSharpen(warped);
              processed = tempToDelete ?? warped;
            }
            break;
        }
        preSw.stop();

        final bool detected = processed != null;
        final File ocrTarget = processed ?? imageFile;

        final ocrSw = Stopwatch()..start();
        final RecognizedText ocrResult = await recognizeFile(ocrTarget);
        ocrSw.stop();

        final parseSw = Stopwatch()..start();
        final KtpModel model = KtpExtractor.extractFromOcr(ocrResult);
        parseSw.stop();

        final memAfter = await MemorySnapshot.readProcStatus();
        final MemorySnapshot memory = MemorySnapshot(
          baselineRssKb: memBefore['vmRssKb'],
          rssAfterKb: memAfter['vmRssKb'],
          vmHwmPeakKb: memAfter['vmHwmKb'],
          source: (Platform.isAndroid || Platform.isLinux)
              ? '/proc/self/status (VmRSS/VmHWM)'
              : 'unavailable on ${Platform.operatingSystem}',
        );

        final perspectiveQuality = await _evaluatePerspectiveQuality(
          processed: processed,
          originalOcr: originalOcr,
          processedOcr: ocrResult,
          hasCornerGroundTruth: hasCornerGt,
        );

        final Map<String, bool> matches = {};
        final StringBuffer gtConcat = StringBuffer();
        final StringBuffer predConcat = StringBuffer();
        for (final field in _evaluatedFields) {
          final String expected = normalizeFieldValue(
            (gt[field] as String?) ?? '',
            field: field,
          );
          final String actual = normalizeFieldValue(
            _readField(model, field) ?? '',
            field: field,
          );
          if (expected.isNotEmpty) {
            matches[field] = actual == expected;
            gtConcat.write('$expected ');
            predConcat.write('$actual ');
          }
        }

        final String gtStr = gtConcat.toString().trim();
        final String predStr = predConcat.toString().trim();

        results.add(
          SampleResult(
            sampleId: id,
            condition: condition,
            candidate: candidate,
            imageResolution: resolution,
            fileSizeBytes: fileSizeBytes,
            detectionSuccess: detected,
            preprocessMs: preSw.elapsedMilliseconds,
            ocrMs: ocrSw.elapsedMilliseconds,
            parseMs: parseSw.elapsedMilliseconds,
            memory: memory,
            perspectiveQuality: perspectiveQuality,
            glare: glare,
            fieldExactMatch: matches,
            cer: computeCer(gtStr, predStr),
            wer: computeWer(gtStr, predStr),
          ),
        );

        if (tempToDelete != null && await tempToDelete.exists()) {
          await tempToDelete.delete();
        }
      }
    }

    return {
      'device': device.toJson(),
      'results': results.map((r) => r.toJson()).toList(),
    };
  }

  /// Consistent normalization for CER/WER and field exact match.
  ///
  /// - Case-insensitive and whitespace-normalized.
  /// - Normalizes date separators (`DD/MM/YYYY` or `DD.MM.YYYY` -> `DD-MM-YYYY`).
  /// - Strictly preserves all characters in `nik` so OCR confusions
  ///   (e.g. `O` vs `0`, `I` vs `1`) are never hidden.
  static String normalizeFieldValue(String raw, {required String field}) {
    String s = raw.toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return s;

    if (field == 'nik') {
      // Only strip spaces around digits; do NOT rewrite lookalike characters.
      return s.replaceAll(' ', '');
    }

    if (field == 'birthDay') {
      final m = RegExp(r'^(\d{2})[/\.\-](\d{2})[/\.\-](\d{4})$').firstMatch(s);
      if (m != null) {
        return '${m.group(1)}-${m.group(2)}-${m.group(3)}';
      }
      return s;
    }

    // Light punctuation normalization for text fields (preserve alphanumeric & spaces).
    s = s
        .replaceAll(RegExp(r'[,;:]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return s;
  }

  static String? _readField(KtpModel m, String field) {
    switch (field) {
      case 'nik':
        return m.nik;
      case 'name':
        return m.name;
      case 'placeBirth':
        return m.placeBirth;
      case 'birthDay':
        return m.birthDay;
      case 'gender':
        return m.gender;
      case 'address':
        return m.address;
      case 'rt':
        return m.rt;
      case 'rw':
        return m.rw;
      default:
        return null;
    }
  }

  static double computeCer(String reference, String hypothesis) {
    if (reference.isEmpty) return hypothesis.isEmpty ? 0.0 : 1.0;
    return _levenshtein(reference.split(''), hypothesis.split('')) /
        reference.length;
  }

  static double computeWer(String reference, String hypothesis) {
    final refWords =
        reference.isEmpty ? <String>[] : reference.split(RegExp(r'\s+'));
    final hypWords =
        hypothesis.isEmpty ? <String>[] : hypothesis.split(RegExp(r'\s+'));
    if (refWords.isEmpty) return hypWords.isEmpty ? 0.0 : 1.0;
    return _levenshtein(refWords, hypWords) / refWords.length;
  }

  static int _levenshtein<T>(List<T> a, List<T> b) {
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    final List<int> prev = List<int>.generate(b.length + 1, (i) => i);
    final List<int> curr = List<int>.filled(b.length + 1, 0);
    for (int i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (int j = 1; j <= b.length; j++) {
        final int cost = a[i - 1] == b[j - 1] ? 0 : 1;
        curr[j] = min(
          min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      for (int j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }
}
