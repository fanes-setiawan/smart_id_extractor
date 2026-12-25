import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:smart_id_extractor/smart_id_extractor.dart';

/// Ordered list of all 17 KTP fields tracked by the dataset evaluation harness.
const List<String> kKtpEvalFields = [
  'nik',
  'name',
  'placeBirth',
  'birthDay',
  'gender',
  'address',
  'rt',
  'rw',
  'subDistrict',
  'district',
  'city',
  'province',
  'religion',
  'marital',
  'occupation',
  'nationality',
  'validUntil',
];

/// Critical fields whose mismatch when [KtpModel.isDukcapilReady] is `true`
/// constitutes an identity safety false acceptance.
const Set<String> kCriticalSafetyFields = {
  'nik',
  'name',
  'placeBirth',
  'birthDay',
  'gender',
  'address',
  'subDistrict',
  'district',
  'city',
  'province',
};

const Set<String> kAddressRegionSafetyFields = {
  'address',
  'subDistrict',
  'district',
  'city',
  'province',
};

/// Ground-truth entry for a single anonymized KTP image.
class KtpEvaluationSample {
  final String id;
  final String file;
  final String condition;
  final bool enabled;
  final Map<String, String> groundTruth;

  const KtpEvaluationSample({
    required this.id,
    required this.file,
    required this.condition,
    this.enabled = true,
    required this.groundTruth,
  });

  factory KtpEvaluationSample.fromJson(Map<String, dynamic> json) {
    final gtRaw = json['ground_truth'] as Map<String, dynamic>? ?? const {};
    final Map<String, String> gt = {};
    for (final field in kKtpEvalFields) {
      final val = gtRaw[field]?.toString().trim();
      if (val != null && val.isNotEmpty) {
        gt[field] = val;
      }
    }
    return KtpEvaluationSample(
      id: (json['id'] ?? '').toString(),
      file: (json['file'] ?? '').toString(),
      condition: (json['condition'] ?? 'unspecified').toString(),
      enabled: json['enabled'] as bool? ?? true,
      groundTruth: Map.unmodifiable(gt),
    );
  }
}

/// Record of a manifest sample that was skipped or failed before OCR completed.
class KtpSkippedSample {
  final String sampleId;
  final String condition;
  final String reason;

  const KtpSkippedSample({
    required this.sampleId,
    required this.condition,
    required this.reason,
  });

  Map<String, dynamic> toJson() => {
        'sample_id': sampleId,
        'condition': condition,
        'reason': reason,
      };
}

/// Evaluation result for a single anonymized KTP image (PII-free output).
class KtpSampleEvaluation {
  final String sampleId;
  final String condition;
  final Map<String, bool?> fieldExactMatch;
  final bool? addressNormalizedMatch;
  final double? nikCer;
  final double? nameCer;
  final double? addressCer;
  final bool isStructurallyValid;
  final bool isDukcapilReady;
  final bool readabilityValid;
  final String? readabilityError;
  final List<String> fieldsNeedingVerification;
  final double confidenceScore;
  final double pipelineConfidence;
  final double textConfidence;
  final double fieldValidationConfidence;
  final double addressMatchConfidence;
  final int processingTimeMs;
  final List<String> mismatchedFields;
  final bool nikFalseAcceptance;
  final bool birthDayFalseAcceptance;
  final bool genderFalseAcceptance;
  final bool addressRegionFalseAcceptance;
  final bool hasAnyCriticalFalseAcceptance;
  final bool isFalseRejectionReadiness;
  final bool isFalseRejectionReadability;

  const KtpSampleEvaluation({
    required this.sampleId,
    required this.condition,
    required this.fieldExactMatch,
    required this.addressNormalizedMatch,
    required this.nikCer,
    required this.nameCer,
    required this.addressCer,
    required this.isStructurallyValid,
    required this.isDukcapilReady,
    required this.readabilityValid,
    required this.readabilityError,
    required this.fieldsNeedingVerification,
    required this.confidenceScore,
    required this.pipelineConfidence,
    required this.textConfidence,
    required this.fieldValidationConfidence,
    required this.addressMatchConfidence,
    required this.processingTimeMs,
    required this.mismatchedFields,
    required this.nikFalseAcceptance,
    required this.birthDayFalseAcceptance,
    required this.genderFalseAcceptance,
    required this.addressRegionFalseAcceptance,
    required this.hasAnyCriticalFalseAcceptance,
    required this.isFalseRejectionReadiness,
    required this.isFalseRejectionReadability,
  });

  bool get needsManualVerification => fieldsNeedingVerification.isNotEmpty;

  bool get isFailedCase =>
      mismatchedFields.isNotEmpty ||
      hasAnyCriticalFalseAcceptance ||
      isFalseRejectionReadiness ||
      isFalseRejectionReadability;

  Map<String, dynamic> toJson() => {
        'sample_id': sampleId,
        'condition': condition,
        'field_exact_match': fieldExactMatch,
        'address_normalized_match': addressNormalizedMatch,
        'cer': {
          'nik': _round4(nikCer),
          'name': _round4(nameCer),
          'address': _round4(addressCer),
        },
        'is_structurally_valid': isStructurallyValid,
        'is_dukcapil_ready': isDukcapilReady,
        'readability_valid': readabilityValid,
        'readability_error': readabilityError,
        'fields_needing_verification': fieldsNeedingVerification,
        'confidences': {
          'confidence_score': confidenceScore,
          'pipeline_confidence': pipelineConfidence,
          'text_confidence': textConfidence,
          'field_validation_confidence': fieldValidationConfidence,
          'address_match_confidence': addressMatchConfidence,
        },
        'processing_time_ms': processingTimeMs,
        'mismatched_fields': mismatchedFields,
        'safety': {
          'nik_false_acceptance': nikFalseAcceptance,
          'birth_day_false_acceptance': birthDayFalseAcceptance,
          'gender_false_acceptance': genderFalseAcceptance,
          'address_region_false_acceptance': addressRegionFalseAcceptance,
          'any_critical_false_acceptance': hasAnyCriticalFalseAcceptance,
          'false_rejection_readiness': isFalseRejectionReadiness,
          'false_rejection_readability': isFalseRejectionReadability,
        },
      };
}

class KtpFieldAccuracySummary {
  final String field;
  final int matched;
  final int total;

  const KtpFieldAccuracySummary({
    required this.field,
    required this.matched,
    required this.total,
  });

  double get rate => total == 0 ? 0.0 : matched / total;

  Map<String, dynamic> toJson() => {
        'matched': matched,
        'total': total,
        'rate': double.parse(rate.toStringAsFixed(4)),
      };
}

class KtpConfidenceDistribution {
  final double mean;
  final Map<String, int> buckets;

  const KtpConfidenceDistribution({
    required this.mean,
    required this.buckets,
  });

  Map<String, dynamic> toJson() => {
        'mean': double.parse(mean.toStringAsFixed(4)),
        'buckets': buckets,
      };
}

class KtpSafetyMetrics {
  final int totalSamples;
  final int nikFalseAcceptanceCount;
  final int nikEvaluatedCount;
  final int birthDayFalseAcceptanceCount;
  final int birthDayEvaluatedCount;
  final int genderFalseAcceptanceCount;
  final int genderEvaluatedCount;
  final int addressRegionFalseAcceptanceCount;
  final int addressRegionEvaluatedCount;
  final int overallCriticalFalseAcceptanceCount;
  final int falseRejectionReadinessCount;
  final int falseRejectionReadabilityCount;
  final int accurateCoreTotalCount;
  final int manualVerificationCount;

  const KtpSafetyMetrics({
    required this.totalSamples,
    required this.nikFalseAcceptanceCount,
    required this.nikEvaluatedCount,
    required this.birthDayFalseAcceptanceCount,
    required this.birthDayEvaluatedCount,
    required this.genderFalseAcceptanceCount,
    required this.genderEvaluatedCount,
    required this.addressRegionFalseAcceptanceCount,
    required this.addressRegionEvaluatedCount,
    required this.overallCriticalFalseAcceptanceCount,
    required this.falseRejectionReadinessCount,
    required this.falseRejectionReadabilityCount,
    required this.accurateCoreTotalCount,
    required this.manualVerificationCount,
  });

  static double _rate(int count, int denom) =>
      denom == 0 ? 0.0 : double.parse((count / denom).toStringAsFixed(4));

  double get nikFalseAcceptanceRate =>
      _rate(nikFalseAcceptanceCount, nikEvaluatedCount);
  double get birthDayFalseAcceptanceRate =>
      _rate(birthDayFalseAcceptanceCount, birthDayEvaluatedCount);
  double get genderFalseAcceptanceRate =>
      _rate(genderFalseAcceptanceCount, genderEvaluatedCount);
  double get addressRegionFalseAcceptanceRate =>
      _rate(addressRegionFalseAcceptanceCount, addressRegionEvaluatedCount);
  double get overallCriticalFalseAcceptanceRate =>
      _rate(overallCriticalFalseAcceptanceCount, totalSamples);
  double get falseRejectionReadinessRate =>
      _rate(falseRejectionReadinessCount, accurateCoreTotalCount);
  double get falseRejectionReadabilityRate =>
      _rate(falseRejectionReadabilityCount, accurateCoreTotalCount);
  double get manualVerificationRate =>
      _rate(manualVerificationCount, totalSamples);

  Map<String, dynamic> toJson() => {
        'false_acceptance': {
          'nik': {
            'count': nikFalseAcceptanceCount,
            'evaluated': nikEvaluatedCount,
            'rate': nikFalseAcceptanceRate,
          },
          'birthDay': {
            'count': birthDayFalseAcceptanceCount,
            'evaluated': birthDayEvaluatedCount,
            'rate': birthDayFalseAcceptanceRate,
          },
          'gender': {
            'count': genderFalseAcceptanceCount,
            'evaluated': genderEvaluatedCount,
            'rate': genderFalseAcceptanceRate,
          },
          'address_and_region': {
            'count': addressRegionFalseAcceptanceCount,
            'evaluated': addressRegionEvaluatedCount,
            'rate': addressRegionFalseAcceptanceRate,
          },
          'overall_critical': {
            'count': overallCriticalFalseAcceptanceCount,
            'evaluated': totalSamples,
            'rate': overallCriticalFalseAcceptanceRate,
          },
        },
        'false_rejection': {
          'readiness_rejected_when_core_accurate': {
            'count': falseRejectionReadinessCount,
            'accurate_core_total': accurateCoreTotalCount,
            'rate': falseRejectionReadinessRate,
          },
          'readability_rejected_when_core_accurate': {
            'count': falseRejectionReadabilityCount,
            'accurate_core_total': accurateCoreTotalCount,
            'rate': falseRejectionReadabilityRate,
          },
        },
        'manual_verification': {
          'count': manualVerificationCount,
          'total': totalSamples,
          'rate': manualVerificationRate,
        },
      };
}

/// Complete anonymized evaluation report with JSON & CSV export utilities.
class KtpEvaluationReport {
  final DateTime generatedAtUtc;
  final int totalManifestSamples;
  final int totalSamples;
  final List<KtpSkippedSample> skippedSamples;
  final Map<String, KtpFieldAccuracySummary> fieldExactMatch;
  final KtpFieldAccuracySummary addressNormalizedMatch;
  final double? meanNikCer;
  final double? meanNameCer;
  final double? meanAddressCer;
  final double avgProcessingTimeMs;
  final int minProcessingTimeMs;
  final int maxProcessingTimeMs;
  final int p95ProcessingTimeMs;
  final KtpSafetyMetrics safety;
  final Map<String, KtpConfidenceDistribution> confidenceDistribution;
  final Map<String, int> conditionCounts;
  final List<KtpSampleEvaluation> failedCases;
  final List<KtpSampleEvaluation> samples;

  const KtpEvaluationReport({
    required this.generatedAtUtc,
    int? totalManifestSamples,
    required this.totalSamples,
    this.skippedSamples = const [],
    required this.fieldExactMatch,
    required this.addressNormalizedMatch,
    required this.meanNikCer,
    required this.meanNameCer,
    required this.meanAddressCer,
    required this.avgProcessingTimeMs,
    required this.minProcessingTimeMs,
    required this.maxProcessingTimeMs,
    required this.p95ProcessingTimeMs,
    required this.safety,
    required this.confidenceDistribution,
    required this.conditionCounts,
    required this.failedCases,
    required this.samples,
  }) : totalManifestSamples =
            totalManifestSamples ?? (totalSamples + skippedSamples.length);

  Map<String, dynamic> toJson() => {
        'generated_at_utc': generatedAtUtc.toIso8601String(),
        'total_manifest_samples': totalManifestSamples,
        'total_samples': totalSamples,
        'skipped_count': skippedSamples.length,
        'skipped_samples': skippedSamples.map((s) => s.toJson()).toList(),
        'condition_counts': conditionCounts,
        'field_exact_match': {
          for (final entry in fieldExactMatch.entries)
            entry.key: entry.value.toJson(),
        },
        'address_normalized_match': addressNormalizedMatch.toJson(),
        'mean_cer': {
          'nik': _round4(meanNikCer),
          'name': _round4(meanNameCer),
          'address': _round4(meanAddressCer),
        },
        'processing_time_ms': {
          'avg': double.parse(avgProcessingTimeMs.toStringAsFixed(2)),
          'min': minProcessingTimeMs,
          'max': maxProcessingTimeMs,
          'p95': p95ProcessingTimeMs,
        },
        'safety_metrics': safety.toJson(),
        'confidence_distribution': {
          for (final entry in confidenceDistribution.entries)
            entry.key: entry.value.toJson(),
        },
        'failed_cases': failedCases
            .map((s) => {
                  'sample_id': s.sampleId,
                  'condition': s.condition,
                  'mismatched_fields': s.mismatchedFields,
                  'is_structurally_valid': s.isStructurallyValid,
                  'is_dukcapil_ready': s.isDukcapilReady,
                  'readability_valid': s.readabilityValid,
                  'readability_error': s.readabilityError,
                  'fields_needing_verification': s.fieldsNeedingVerification,
                  'confidence_score': s.confidenceScore,
                  'processing_time_ms': s.processingTimeMs,
                })
            .toList(),
        'samples': samples.map((s) => s.toJson()).toList(),
      };

  String toJsonString({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());

  /// Exports aggregate field accuracy, CER, safety, and timing summary as CSV.
  String toSummaryCsv() {
    final buf = StringBuffer();
    buf.writeln('section,metric,matched_or_count,total_or_evaluated,value');
    buf.writeln(_csvRow([
      'overview',
      'total_samples',
      totalSamples,
      totalSamples,
      totalSamples
    ]));
    buf.writeln(_csvRow([
      'overview',
      'skipped_samples',
      skippedSamples.length,
      totalManifestSamples,
      skippedSamples.length,
    ]));
    buf.writeln(_csvRow([
      'timing',
      'avg_processing_time_ms',
      '',
      totalSamples,
      avgProcessingTimeMs.toStringAsFixed(2),
    ]));
    buf.writeln(_csvRow([
      'timing',
      'p95_processing_time_ms',
      '',
      totalSamples,
      p95ProcessingTimeMs,
    ]));
    for (final entry in fieldExactMatch.entries) {
      buf.writeln(_csvRow([
        'exact_match',
        entry.key,
        entry.value.matched,
        entry.value.total,
        entry.value.rate.toStringAsFixed(4),
      ]));
    }
    buf.writeln(_csvRow([
      'normalized_match',
      'address',
      addressNormalizedMatch.matched,
      addressNormalizedMatch.total,
      addressNormalizedMatch.rate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow(['cer', 'nik', '', '', _round4(meanNikCer) ?? '']));
    buf.writeln(_csvRow(['cer', 'name', '', '', _round4(meanNameCer) ?? '']));
    buf.writeln(
        _csvRow(['cer', 'address', '', '', _round4(meanAddressCer) ?? '']));
    buf.writeln(_csvRow([
      'safety',
      'false_acceptance_nik',
      safety.nikFalseAcceptanceCount,
      safety.nikEvaluatedCount,
      safety.nikFalseAcceptanceRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'false_acceptance_birthDay',
      safety.birthDayFalseAcceptanceCount,
      safety.birthDayEvaluatedCount,
      safety.birthDayFalseAcceptanceRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'false_acceptance_gender',
      safety.genderFalseAcceptanceCount,
      safety.genderEvaluatedCount,
      safety.genderFalseAcceptanceRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'false_acceptance_address_region',
      safety.addressRegionFalseAcceptanceCount,
      safety.addressRegionEvaluatedCount,
      safety.addressRegionFalseAcceptanceRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'false_rejection_readiness',
      safety.falseRejectionReadinessCount,
      safety.accurateCoreTotalCount,
      safety.falseRejectionReadinessRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'false_rejection_readability',
      safety.falseRejectionReadabilityCount,
      safety.accurateCoreTotalCount,
      safety.falseRejectionReadabilityRate.toStringAsFixed(4),
    ]));
    buf.writeln(_csvRow([
      'safety',
      'manual_verification_rate',
      safety.manualVerificationCount,
      safety.totalSamples,
      safety.manualVerificationRate.toStringAsFixed(4),
    ]));
    return buf.toString();
  }

  /// Exports anonymized per-sample metrics as CSV (safe to inspect without PII).
  String toPerSampleCsv() {
    final headers = [
      'sample_id',
      'condition',
      'processing_time_ms',
      'is_structurally_valid',
      'is_dukcapil_ready',
      'readability_valid',
      'confidence_score',
      'pipeline_confidence',
      'text_confidence',
      'field_validation_confidence',
      'address_match_confidence',
      'nik_cer',
      'name_cer',
      'address_cer',
      'address_normalized_match',
      'mismatched_fields',
      'fields_needing_verification',
      'any_critical_false_acceptance',
      'false_rejection_readiness',
      'false_rejection_readability',
      for (final f in kKtpEvalFields) 'match_$f',
    ];
    final buf = StringBuffer()..writeln(_csvRow(headers));
    for (final s in samples) {
      buf.writeln(_csvRow([
        s.sampleId,
        s.condition,
        s.processingTimeMs,
        s.isStructurallyValid,
        s.isDukcapilReady,
        s.readabilityValid,
        s.confidenceScore,
        s.pipelineConfidence,
        s.textConfidence,
        s.fieldValidationConfidence,
        s.addressMatchConfidence,
        _round4(s.nikCer) ?? '',
        _round4(s.nameCer) ?? '',
        _round4(s.addressCer) ?? '',
        s.addressNormalizedMatch ?? '',
        s.mismatchedFields.join('|'),
        s.fieldsNeedingVerification.join('|'),
        s.hasAnyCriticalFalseAcceptance,
        s.isFalseRejectionReadiness,
        s.isFalseRejectionReadability,
        for (final f in kKtpEvalFields) s.fieldExactMatch[f] ?? '',
      ]));
    }
    return buf.toString();
  }

  Future<Map<String, File>> exportReports(Directory outDir) async {
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }
    final jsonFile = File('${outDir.path}/ktp_evaluation_report.json');
    final summaryCsvFile = File('${outDir.path}/ktp_evaluation_summary.csv');
    final samplesCsvFile = File('${outDir.path}/ktp_evaluation_samples.csv');

    await jsonFile.writeAsString(toJsonString());
    await summaryCsvFile.writeAsString(toSummaryCsv());
    await samplesCsvFile.writeAsString(toPerSampleCsv());

    return {
      'json': jsonFile,
      'summary_csv': summaryCsvFile,
      'samples_csv': samplesCsvFile,
    };
  }
}

/// Evaluates KTP extraction accuracy, CER, and Dukcapil safety metrics on a
/// local anonymized dataset manifest without modifying parser or OCR engine.
class KtpDatasetEvaluator {
  KtpDatasetEvaluator._();

  /// Loads [KtpEvaluationSample] records from a dataset JSON manifest.
  static Future<List<KtpEvaluationSample>> loadManifest(
      File manifestFile) async {
    final decoded =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    final rawSamples = decoded['samples'] as List<dynamic>? ?? const [];
    return rawSamples
        .map((e) => KtpEvaluationSample.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Runs evaluation using the production extraction pipeline on every enabled image
  /// declared in [manifestFile], optionally writing JSON & CSV reports to [outputDir].
  /// Disabled or missing-file (when [skipMissingFiles] is true) samples are tracked
  /// in [KtpEvaluationReport.skippedSamples] and excluded from metric denominators.
  static Future<KtpEvaluationReport> runFromManifest(
    File manifestFile, {
    Directory? outputDir,
    Future<KtpModel> Function(File imageFile)? extractor,
    KtpValidationOptions readabilityOptions = const KtpValidationOptions(),
    bool skipMissingFiles = false,
  }) async {
    final samples = await loadManifest(manifestFile);
    final datasetDir = manifestFile.parent;
    final runExtractor = extractor ?? _defaultProductionExtractor;

    final List<KtpSampleEvaluation> evaluations = [];
    final List<KtpSkippedSample> skipped = [];
    for (final sample in samples) {
      if (!sample.enabled) {
        skipped.add(KtpSkippedSample(
          sampleId: sample.id,
          condition: sample.condition,
          reason: 'disabled_in_manifest',
        ));
        continue;
      }

      final imageFile = File(sample.file.startsWith('/')
          ? sample.file
          : '${datasetDir.path}/${sample.file}');
      if (!await imageFile.exists()) {
        if (skipMissingFiles) {
          skipped.add(KtpSkippedSample(
            sampleId: sample.id,
            condition: sample.condition,
            reason: 'image_file_missing',
          ));
          continue;
        }
        throw FileSystemException(
          'Dataset image not found for sample "${sample.id}"',
          imageFile.path,
        );
      }

      final sw = Stopwatch()..start();
      final model = await runExtractor(imageFile);
      sw.stop();

      evaluations.add(
        evaluateModel(
          sample: sample,
          model: model,
          processingTimeMs: sw.elapsedMilliseconds,
          readabilityOptions: readabilityOptions,
        ),
      );
    }

    final report = buildReport(
      evaluations,
      skippedSamples: skipped,
      totalManifestSamples: samples.length,
    );
    if (outputDir != null) {
      await report.exportReports(outputDir);
    }
    return report;
  }

  static Future<KtpModel> _defaultProductionExtractor(File imageFile) async {
    final cropped = await KtpExtractor.cropImageForKtp(imageFile);
    return KtpExtractor.extractKtpWithZoomFallback(
      primaryImage: cropped ?? imageFile,
      originalImage: imageFile,
      options: const KtpValidationOptions(strictReadability: false),
    );
  }

  /// Evaluates a single extracted [KtpModel] against its [KtpEvaluationSample].
  static KtpSampleEvaluation evaluateModel({
    required KtpEvaluationSample sample,
    required KtpModel model,
    required int processingTimeMs,
    KtpValidationOptions readabilityOptions = const KtpValidationOptions(),
  }) {
    final readability = KtpExtractor.validateKtpReadability(
      model,
      options: readabilityOptions,
    );

    final Map<String, bool?> exactMatches = {};
    final List<String> mismatchedFields = [];
    for (final field in kKtpEvalFields) {
      final gtRaw = sample.groundTruth[field];
      if (gtRaw == null || gtRaw.trim().isEmpty) {
        exactMatches[field] = null;
        continue;
      }
      final predRaw = readModelField(model, field) ?? '';
      final gtNorm = normalizeForComparison(gtRaw, field: field);
      final predNorm = normalizeForComparison(predRaw, field: field);
      final isMatch = predNorm.isNotEmpty && gtNorm == predNorm;
      exactMatches[field] = isMatch;
      if (!isMatch) {
        mismatchedFields.add(field);
      }
    }

    bool? addressNormMatch;
    final gtAddr = sample.groundTruth['address'];
    if (gtAddr != null && gtAddr.trim().isNotEmpty) {
      final predAddr = model.address ?? '';
      addressNormMatch = predAddr.trim().isNotEmpty &&
          normalizeAddressLoose(gtAddr) == normalizeAddressLoose(predAddr);
    }

    double? fieldCer(String field) {
      final gt = sample.groundTruth[field];
      if (gt == null || gt.trim().isEmpty) return null;
      final gtNorm = normalizeForComparison(gt, field: field);
      final predNorm = normalizeForComparison(
          readModelField(model, field) ?? '',
          field: field);
      return computeCer(gtNorm, predNorm);
    }

    final bool nikFa = model.isDukcapilReady && exactMatches['nik'] == false;
    final bool nameFa = model.isDukcapilReady && exactMatches['name'] == false;
    final bool placeFa =
        model.isDukcapilReady && exactMatches['placeBirth'] == false;
    final bool birthFa =
        model.isDukcapilReady && exactMatches['birthDay'] == false;
    final bool genderFa =
        model.isDukcapilReady && exactMatches['gender'] == false;
    final bool addrRegionFa = model.isDukcapilReady &&
        kAddressRegionSafetyFields.any((f) => exactMatches[f] == false);
    final bool anyCriticalFa =
        nikFa || nameFa || placeFa || birthFa || genderFa || addrRegionFa;

    final evaluatedCoreFields = kKtpEvalFields
        .where(
            (f) => kCriticalSafetyFields.contains(f) && exactMatches[f] != null)
        .toList();
    final bool coreAllAccurate = evaluatedCoreFields.isNotEmpty &&
        evaluatedCoreFields.every((f) => exactMatches[f] == true);

    final bool falseRejectionReadiness =
        coreAllAccurate && !model.isDukcapilReady;
    final bool falseRejectionReadability =
        coreAllAccurate && !readability.isValid;

    return KtpSampleEvaluation(
      sampleId: sample.id,
      condition: sample.condition,
      fieldExactMatch: Map.unmodifiable(exactMatches),
      addressNormalizedMatch: addressNormMatch,
      nikCer: fieldCer('nik'),
      nameCer: fieldCer('name'),
      addressCer: fieldCer('address'),
      isStructurallyValid: model.isStructurallyValid,
      isDukcapilReady: model.isDukcapilReady,
      readabilityValid: readability.isValid,
      readabilityError: _sanitizeReadabilityError(readability.errorMessage),
      fieldsNeedingVerification:
          List<String>.unmodifiable(model.fieldsNeedingVerification),
      confidenceScore: model.confidenceScore,
      pipelineConfidence: model.pipelineConfidence,
      textConfidence: model.textConfidence,
      fieldValidationConfidence: model.fieldValidationConfidence,
      addressMatchConfidence: model.addressMatchConfidence,
      processingTimeMs: processingTimeMs,
      mismatchedFields: List<String>.unmodifiable(mismatchedFields),
      nikFalseAcceptance: nikFa,
      birthDayFalseAcceptance: birthFa,
      genderFalseAcceptance: genderFa,
      addressRegionFalseAcceptance: addrRegionFa,
      hasAnyCriticalFalseAcceptance: anyCriticalFa,
      isFalseRejectionReadiness: falseRejectionReadiness,
      isFalseRejectionReadability: falseRejectionReadability,
    );
  }

  /// Aggregates per-sample evaluations into a summary + exportable report.
  static KtpEvaluationReport buildReport(
    List<KtpSampleEvaluation> samples, {
    List<KtpSkippedSample> skippedSamples = const [],
    int? totalManifestSamples,
  }) {
    final Map<String, KtpFieldAccuracySummary> fieldSummary = {};
    for (final field in kKtpEvalFields) {
      int matched = 0;
      int total = 0;
      for (final s in samples) {
        final v = s.fieldExactMatch[field];
        if (v != null) {
          total++;
          if (v) matched++;
        }
      }
      fieldSummary[field] = KtpFieldAccuracySummary(
        field: field,
        matched: matched,
        total: total,
      );
    }

    int addrNormMatched = 0;
    int addrNormTotal = 0;
    for (final s in samples) {
      if (s.addressNormalizedMatch != null) {
        addrNormTotal++;
        if (s.addressNormalizedMatch!) addrNormMatched++;
      }
    }

    double? meanOf(Iterable<double?> vals) {
      final list = vals.whereType<double>().toList();
      if (list.isEmpty) return null;
      return list.reduce((a, b) => a + b) / list.length;
    }

    final times = samples.map((s) => s.processingTimeMs).toList()..sort();
    final double avgTime =
        times.isEmpty ? 0.0 : times.reduce((a, b) => a + b) / times.length;
    final int minTime = times.isEmpty ? 0 : times.first;
    final int maxTime = times.isEmpty ? 0 : times.last;
    final int p95Time = times.isEmpty
        ? 0
        : times[((times.length - 1) * 0.95).ceil().clamp(0, times.length - 1)];

    int countWhere(bool Function(KtpSampleEvaluation s) pred) =>
        samples.where(pred).length;

    final int coreAccTotal = samples
        .where((s) =>
            s.mismatchedFields
                .where((f) =>
                    f == 'nik' ||
                    f == 'name' ||
                    f == 'placeBirth' ||
                    f == 'birthDay' ||
                    f == 'gender' ||
                    kAddressRegionSafetyFields.contains(f))
                .isEmpty &&
            s.fieldExactMatch.values.any((v) => v != null))
        .length;

    final safety = KtpSafetyMetrics(
      totalSamples: samples.length,
      nikFalseAcceptanceCount: countWhere((s) => s.nikFalseAcceptance),
      nikEvaluatedCount: countWhere((s) => s.fieldExactMatch['nik'] != null),
      birthDayFalseAcceptanceCount:
          countWhere((s) => s.birthDayFalseAcceptance),
      birthDayEvaluatedCount:
          countWhere((s) => s.fieldExactMatch['birthDay'] != null),
      genderFalseAcceptanceCount: countWhere((s) => s.genderFalseAcceptance),
      genderEvaluatedCount:
          countWhere((s) => s.fieldExactMatch['gender'] != null),
      addressRegionFalseAcceptanceCount:
          countWhere((s) => s.addressRegionFalseAcceptance),
      addressRegionEvaluatedCount: countWhere((s) =>
          kAddressRegionSafetyFields.any((f) => s.fieldExactMatch[f] != null)),
      overallCriticalFalseAcceptanceCount:
          countWhere((s) => s.hasAnyCriticalFalseAcceptance),
      falseRejectionReadinessCount:
          countWhere((s) => s.isFalseRejectionReadiness),
      falseRejectionReadabilityCount:
          countWhere((s) => s.isFalseRejectionReadability),
      accurateCoreTotalCount: coreAccTotal,
      manualVerificationCount: countWhere((s) => s.needsManualVerification),
    );

    final Map<String, KtpConfidenceDistribution> confDist = {
      'confidenceScore':
          _buildDistribution(samples.map((s) => s.confidenceScore)),
      'pipelineConfidence':
          _buildDistribution(samples.map((s) => s.pipelineConfidence)),
      'textConfidence':
          _buildDistribution(samples.map((s) => s.textConfidence)),
      'fieldValidationConfidence':
          _buildDistribution(samples.map((s) => s.fieldValidationConfidence)),
      'addressMatchConfidence':
          _buildDistribution(samples.map((s) => s.addressMatchConfidence)),
    };

    final Map<String, int> condCounts = {};
    for (final s in samples) {
      condCounts[s.condition] = (condCounts[s.condition] ?? 0) + 1;
    }

    return KtpEvaluationReport(
      generatedAtUtc: DateTime.now().toUtc(),
      totalManifestSamples:
          totalManifestSamples ?? (samples.length + skippedSamples.length),
      totalSamples: samples.length,
      skippedSamples: List.unmodifiable(skippedSamples),
      fieldExactMatch: Map.unmodifiable(fieldSummary),
      addressNormalizedMatch: KtpFieldAccuracySummary(
        field: 'address_normalized',
        matched: addrNormMatched,
        total: addrNormTotal,
      ),
      meanNikCer: meanOf(samples.map((s) => s.nikCer)),
      meanNameCer: meanOf(samples.map((s) => s.nameCer)),
      meanAddressCer: meanOf(samples.map((s) => s.addressCer)),
      avgProcessingTimeMs: avgTime,
      minProcessingTimeMs: minTime,
      maxProcessingTimeMs: maxTime,
      p95ProcessingTimeMs: p95Time,
      safety: safety,
      confidenceDistribution: Map.unmodifiable(confDist),
      conditionCounts: Map.unmodifiable(condCounts),
      failedCases:
          List.unmodifiable(samples.where((s) => s.isFailedCase).toList()),
      samples: List.unmodifiable(samples),
    );
  }

  /// Conservative comparison normalization:
  /// - NIK, birthDay, rt, rw keep exact digit & format characters (trimmed only);
  ///   never hides `O/0`, `L/1`, or date digit discrepancies.
  /// - Text fields normalize case and collapse repeated whitespace only.
  static String normalizeForComparison(String raw, {required String field}) {
    final upper = raw.toUpperCase().trim();
    if (field == 'nik' ||
        field == 'birthDay' ||
        field == 'rt' ||
        field == 'rw') {
      return upper.replaceAll(RegExp(r'\s+'), '');
    }
    return upper.replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Looser address normalization solely for tracking `addressNormalizedMatch`
  /// alongside strict `fieldExactMatch['address']`.
  static String normalizeAddressLoose(String raw) {
    return raw
        .toUpperCase()
        .replaceAll('.', ' ')
        .replaceAll(',', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String? readModelField(KtpModel m, String field) {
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
      case 'subDistrict':
        return m.subDistrict;
      case 'district':
        return m.district;
      case 'city':
        return m.city;
      case 'province':
        return m.province;
      case 'religion':
        return m.religion;
      case 'marital':
        return m.marital;
      case 'occupation':
        return m.occupation;
      case 'nationality':
        return m.nationality;
      case 'validUntil':
        return m.validUntil;
      default:
        return null;
    }
  }

  static double computeCer(String reference, String hypothesis) {
    if (reference.isEmpty) return hypothesis.isEmpty ? 0.0 : 1.0;
    return _levenshtein(reference.split(''), hypothesis.split('')) /
        reference.length;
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

  static KtpConfidenceDistribution _buildDistribution(Iterable<double> scores) {
    final list = scores.toList();
    final buckets = <String, int>{
      '0.00-0.49': 0,
      '0.50-0.69': 0,
      '0.70-0.84': 0,
      '0.85-1.00': 0,
    };
    for (final v in list) {
      if (v < 0.50) {
        buckets['0.00-0.49'] = buckets['0.00-0.49']! + 1;
      } else if (v < 0.70) {
        buckets['0.50-0.69'] = buckets['0.50-0.69']! + 1;
      } else if (v < 0.85) {
        buckets['0.70-0.84'] = buckets['0.70-0.84']! + 1;
      } else {
        buckets['0.85-1.00'] = buckets['0.85-1.00']! + 1;
      }
    }
    final mean =
        list.isEmpty ? 0.0 : list.reduce((a, b) => a + b) / list.length;
    return KtpConfidenceDistribution(mean: mean, buckets: buckets);
  }
}

String? _sanitizeReadabilityError(String? message) {
  if (message == null || message.trim().isEmpty) return message;
  // Redact long digit sequences (e.g. NIK values interpolated into error messages)
  return message.replaceAll(RegExp(r'\d{6,}'), '[REDACTED_DIGITS]');
}

double? _round4(double? value) =>
    value == null ? null : double.parse(value.toStringAsFixed(4));

String _csvRow(List<Object?> cells) {
  return cells.map((c) {
    final s = c?.toString() ?? '';
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }).join(',');
}
