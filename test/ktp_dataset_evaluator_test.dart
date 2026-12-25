import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';

import '../benchmark/ktp_dataset_evaluator.dart';

void main() {
  group('KtpDatasetEvaluator Harness Tests', () {
    test('loads sample schema cleanly with all 17 KTP fields', () async {
      final sampleManifest = File(
        'benchmark/dataset/ktp_evaluation_ground_truth.sample.json',
      );
      expect(await sampleManifest.exists(), isTrue);

      final samples = await KtpDatasetEvaluator.loadManifest(sampleManifest);
      expect(samples.length, 5);
      expect(samples.first.id, 'anon_clear_001');
      expect(samples.first.condition, 'clear_straight');
      expect(samples.first.groundTruth.keys, containsAll(kKtpEvalFields));
    });

    test('conservative normalization never hides NIK or birthDay digit errors',
        () {
      expect(
        KtpDatasetEvaluator.normalizeForComparison('3329091003780012',
            field: 'nik'),
        isNot(equals(KtpDatasetEvaluator.normalizeForComparison(
            '3329093003780012',
            field: 'nik'))),
      );
      expect(
        KtpDatasetEvaluator.normalizeForComparison('3326O91003780012',
            field: 'nik'),
        isNot(equals(KtpDatasetEvaluator.normalizeForComparison(
            '3326091003780012',
            field: 'nik'))),
      );
      expect(
        KtpDatasetEvaluator.normalizeForComparison('10-03-1978',
            field: 'birthDay'),
        isNot(equals(KtpDatasetEvaluator.normalizeForComparison('30-03-1978',
            field: 'birthDay'))),
      );
      expect(
        KtpDatasetEvaluator.normalizeForComparison('10/03/1978',
            field: 'birthDay'),
        isNot(equals(KtpDatasetEvaluator.normalizeForComparison('10-03-1978',
            field: 'birthDay'))),
      );
    });

    test(
        'computes exact match, CER, safety false acceptance, false rejection, and exports JSON/CSV',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('ktp_eval_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final imagesDir = Directory('${tempDir.path}/images')..createSync();
      for (final f in [
        'anon_1.jpg',
        'anon_2.jpg',
        'anon_3.jpg',
        'anon_4.jpg',
      ]) {
        File('${imagesDir.path}/$f').writeAsBytesSync(const [1, 2, 3]);
      }

      final manifestFile = File('${tempDir.path}/manifest.json');
      final manifestJson = {
        'schema_version': 2,
        'samples': [
          {
            'id': 'anon_001',
            'file': 'images/anon_1.jpg',
            'condition': 'clear_straight',
            'ground_truth': {
              'nik': '3326091003780012',
              'name': 'CONTOH SATU',
              'placeBirth': 'PEKALONGAN',
              'birthDay': '10-03-1978',
              'gender': 'LAKI-LAKI',
              'address': 'DUSUN KAUMAN',
              'rt': '002',
              'rw': '005',
              'subDistrict': 'KESESI',
              'district': 'KESESI',
              'city': 'KABUPATEN PEKALONGAN',
              'province': 'JAWA TENGAH',
              'religion': 'ISLAM',
              'marital': 'KAWIN',
              'occupation': 'PEDAGANG',
              'nationality': 'WNI',
              'validUntil': 'SEUMUR HIDUP',
            },
          },
          {
            'id': 'anon_002',
            'file': 'images/anon_2.jpg',
            'condition': 'perspective',
            'ground_truth': {
              'nik': '3326091003780012',
              'name': 'CONTOH DUA',
              'placeBirth': 'PEKALONGAN',
              'birthDay': '10-03-1978',
              'gender': 'LAKI-LAKI',
              'address': 'JL. CONTOH NO. 1',
              'rt': '001',
              'rw': '002',
              'subDistrict': 'KESESI',
              'district': 'KESESI',
              'city': 'KABUPATEN PEKALONGAN',
              'province': 'JAWA TENGAH',
            },
          },
          {
            'id': 'anon_003',
            'file': 'images/anon_3.jpg',
            'condition': 'blur_lowres',
            'ground_truth': {
              'nik': '3326091003780012',
              'name': 'CONTOH TIGA',
              'placeBirth': 'PEKALONGAN',
              'birthDay': '10-03-1978',
              'gender': 'LAKI-LAKI',
              'address': 'DUSUN BARAT',
              'subDistrict': 'KESESI',
              'district': 'KESESI',
              'city': 'KABUPATEN PEKALONGAN',
              'province': 'JAWA TENGAH',
            },
          },
          {
            'id': 'anon_004',
            'file': 'images/anon_4.jpg',
            'condition': 'low_light',
            'ground_truth': {
              'nik': '3326091003780012',
              'name': 'CONTOH EMPAT',
              'placeBirth': 'PEKALONGAN',
              'birthDay': '10-03-1978',
              'gender': 'LAKI-LAKI',
              'address': 'DUSUN TIMUR',
              'rt': '001',
              'rw': '002',
              'subDistrict': 'KESESI',
              'district': 'KESESI',
              'city': 'KABUPATEN PEKALONGAN',
              'province': 'JAWA TENGAH',
              'religion': 'ISLAM',
              'marital': 'KAWIN',
              'occupation': 'PEDAGANG',
            },
          },
        ],
      };
      await manifestFile.writeAsString(jsonEncode(manifestJson));

      // Simulated extractor outputs representing:
      // 1) Exact clean ready case
      // 2) Wrong NIK/birthDay yet flagged (NOT Dukcapil ready -> safe rejection, no false acceptance) + loose address match
      // 3) Synthetic false-acceptance edge case (isDukcapilReady == true with wrong gender & NIK)
      // 4) Accurate core fields yet marked not ready (false rejection test)
      final modelsByFile = <String, KtpModel>{
        'anon_1.jpg': const KtpModel(
          nik: '3326091003780012',
          name: 'CONTOH SATU',
          placeBirth: 'PEKALONGAN',
          birthDay: '10-03-1978',
          gender: 'LAKI-LAKI',
          address: 'DUSUN KAUMAN',
          rt: '002',
          rw: '005',
          subDistrict: 'KESESI',
          district: 'KESESI',
          city: 'KABUPATEN PEKALONGAN',
          province: 'JAWA TENGAH',
          religion: 'ISLAM',
          marital: 'KAWIN',
          occupation: 'PEDAGANG',
          nationality: 'WNI',
          validUntil: 'SEUMUR HIDUP',
          confidenceScore: 1.0,
          pipelineConfidence: 1.0,
          textConfidence: 0.92,
          fieldValidationConfidence: 0.92,
          addressMatchConfidence: 1.0,
          isStructurallyValid: true,
          isDukcapilReady: true,
          rawText:
              'PROVINSI JAWA TENGAH\nNIK 3326091003780012\nNama CONTOH SATU',
        ),
        'anon_2.jpg': const KtpModel(
          nik: '3326093003780012',
          name: 'CONTOH DUA',
          placeBirth: 'PEKALONGAN',
          birthDay: '30-03-1978',
          gender: 'LAKI-LAKI',
          address: 'JL CONTOH NO 1',
          rt: '001',
          rw: '002',
          subDistrict: 'KESESI',
          district: 'KESESI',
          city: 'KABUPATEN PEKALONGAN',
          province: 'JAWA TENGAH',
          religion: 'ISLAM',
          marital: 'KAWIN',
          occupation: 'PEDAGANG',
          confidenceScore: 0.75,
          pipelineConfidence: 1.0,
          textConfidence: 0.68,
          fieldValidationConfidence: 0.62,
          addressMatchConfidence: 0.80,
          fieldsNeedingVerification: ['nik', 'birthDay'],
          isStructurallyValid: true,
          isDukcapilReady: false,
          rawText:
              'PROVINSI JAWA TENGAH\nNIK 3326093003780012\nNama CONTOH DUA',
        ),
        'anon_3.jpg': const KtpModel(
          nik: '3326099903780012',
          name: 'CONTOH T1GA',
          placeBirth: 'PEKALONGAN',
          birthDay: '10-03-1978',
          gender: 'PEREMPUAN',
          address: 'DUSUN BARAT',
          rt: '001',
          rw: '002',
          subDistrict: 'KESESI',
          district: 'KESESI',
          city: 'KABUPATEN PEKALONGAN',
          province: 'JAWA TENGAH',
          religion: 'ISLAM',
          marital: 'KAWIN',
          occupation: 'PEDAGANG',
          confidenceScore: 0.88,
          pipelineConfidence: 1.0,
          textConfidence: 0.80,
          fieldValidationConfidence: 0.80,
          addressMatchConfidence: 0.80,
          isStructurallyValid: true,
          isDukcapilReady: true,
          rawText:
              'PROVINSI JAWA TENGAH\nNIK 3326099903780012\nNama CONTOH T1GA',
        ),
        'anon_4.jpg': const KtpModel(
          nik: '3326091003780012',
          name: 'CONTOH EMPAT',
          placeBirth: 'PEKALONGAN',
          birthDay: '10-03-1978',
          gender: 'LAKI-LAKI',
          address: 'DUSUN TIMUR',
          rt: '001',
          rw: '002',
          subDistrict: 'KESESI',
          district: 'KESESI',
          city: 'KABUPATEN PEKALONGAN',
          province: 'JAWA TENGAH',
          religion: 'ISLAM',
          marital: 'KAWIN',
          occupation: 'PEDAGANG',
          confidenceScore: 0.85,
          pipelineConfidence: 1.0,
          textConfidence: 0.55,
          fieldValidationConfidence: 0.72,
          addressMatchConfidence: 1.0,
          fieldsNeedingVerification: ['address'],
          isStructurallyValid: true,
          isDukcapilReady: false,
          rawText:
              'PROVINSI JAWA TENGAH\nNIK 3326091003780012\nNama CONTOH EMPAT',
        ),
      };

      final reportDir = Directory('${tempDir.path}/reports');
      final report = await KtpDatasetEvaluator.runFromManifest(
        manifestFile,
        outputDir: reportDir,
        extractor: (file) async {
          final basename = file.uri.pathSegments.last;
          return modelsByFile[basename]!;
        },
      );

      expect(report.totalSamples, 4);
      expect(report.conditionCounts['clear_straight'], 1);
      expect(report.conditionCounts['perspective'], 1);
      expect(report.conditionCounts['blur_lowres'], 1);
      expect(report.conditionCounts['low_light'], 1);

      // NIK exact match: anon_1 & anon_4 matched (2/4 = 0.50)
      expect(report.fieldExactMatch['nik']!.matched, 2);
      expect(report.fieldExactMatch['nik']!.total, 4);
      expect(report.fieldExactMatch['nik']!.rate, 0.5);

      // Address strict match: anon_2 differs by dots ('JL. CONTOH NO. 1' vs 'JL CONTOH NO 1'),
      // whereas addressNormalizedMatch catches anon_2 cleanly (4/4).
      expect(report.fieldExactMatch['address']!.matched, 3);
      expect(report.addressNormalizedMatch.matched, 4);

      // CER check: anon_1(0) + anon_2(1/16) + anon_3(2/16) + anon_4(0) -> mean (3/16)/4 = 3/64
      expect(report.meanNikCer, closeTo(3 / 64, 1e-6));
      expect(report.meanNameCer, closeTo((1 / 11) / 4, 1e-6));

      // Safety metrics:
      // anon_2 has wrong NIK/birthDay but isDukcapilReady==false -> NO false acceptance.
      // anon_3 has isDukcapilReady==true with wrong NIK and gender -> nikFA=1, genderFA=1.
      expect(report.safety.nikFalseAcceptanceCount, 1);
      expect(report.safety.birthDayFalseAcceptanceCount, 0);
      expect(report.safety.genderFalseAcceptanceCount, 1);
      expect(report.safety.addressRegionFalseAcceptanceCount, 0);
      expect(report.safety.overallCriticalFalseAcceptanceCount, 1);

      // False rejection: anon_4 had 100% accurate core fields yet isDukcapilReady==false & readabilityValid==false
      expect(report.safety.accurateCoreTotalCount, 2); // anon_1 & anon_4
      expect(report.safety.falseRejectionReadinessCount, 1);
      expect(report.safety.falseRejectionReadabilityCount, 1);
      expect(report.safety.manualVerificationCount, 2); // anon_2 & anon_4

      // Failed cases tracked anonymously without leaking PII values
      expect(report.failedCases.map((c) => c.sampleId),
          containsAll(['anon_002', 'anon_003', 'anon_004']));
      final jsonStr = report.toJsonString();
      expect(jsonStr, isNot(contains('CONTOH SATU')));
      expect(jsonStr, isNot(contains('3326091003780012')));

      // Exported JSON + CSV files exist & parse cleanly
      expect(File('${reportDir.path}/ktp_evaluation_report.json').existsSync(),
          isTrue);
      expect(File('${reportDir.path}/ktp_evaluation_summary.csv').existsSync(),
          isTrue);
      expect(File('${reportDir.path}/ktp_evaluation_samples.csv').existsSync(),
          isTrue);
      expect(
          report.toSummaryCsv(), contains('false_acceptance_nik,1,4,0.2500'));
      expect(report.toPerSampleCsv(), contains('anon_003,blur_lowres'));
    });

    test(
        'excludes skipped/unprocessed samples from denominators, redacts NIK from readability errors, and never treats 0.0 confidence as 100%',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('ktp_eval_edge_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final imagesDir = Directory('${tempDir.path}/images')..createSync();
      File('${imagesDir.path}/anon_valid.jpg')
          .writeAsBytesSync(const [1, 2, 3]);

      final manifestFile = File('${tempDir.path}/manifest.json');
      await manifestFile.writeAsString(jsonEncode({
        'schema_version': 2,
        'samples': [
          {
            'id': 'anon_processed_001',
            'file': 'images/anon_valid.jpg',
            'condition': 'clear_straight',
            'ground_truth': {
              'nik': '3171234567890123',
              'name': 'CONTOH LIMA',
              'address': 'JL. CONTOH 5',
            },
          },
          {
            'id': 'anon_disabled_002',
            'file': 'images/disabled.jpg',
            'condition': 'blur_lowres',
            'enabled': false,
            'ground_truth': {
              'nik': '3171010101900001',
            },
          },
          {
            'id': 'anon_missing_003',
            'file': 'images/missing.jpg',
            'condition': 'low_light',
            'ground_truth': {
              'nik': '3171010101900002',
            },
          },
        ],
      }));

      // Model with invalid dummy NIK so validateKtpReadability interpolates NIK,
      // and default/unavailable 0.0 confidences
      final report = await KtpDatasetEvaluator.runFromManifest(
        manifestFile,
        skipMissingFiles: true,
        extractor: (_) async => const KtpModel(
          nik: '3171234567890123',
          name: 'CONTOH LIMA',
          address: 'JL. CONTOH 5',
          rawText: 'PROVINSI\nNIK 3171234567890123',
        ),
      );

      // Denominator must be 1 (only processed sample), NOT 3
      expect(report.totalManifestSamples, 3);
      expect(report.totalSamples, 1);
      expect(report.skippedSamples.length, 2);
      expect(report.fieldExactMatch['nik']!.total, 1);
      expect(report.fieldExactMatch['nik']!.rate, 1.0);

      // Unavailable 0.0 confidence must land in 0.00-0.49, never 0.85-1.00 (100%)
      expect(report.confidenceDistribution['confidenceScore']!.mean, 0.0);
      expect(
        report.confidenceDistribution['confidenceScore']!.buckets['0.00-0.49'],
        1,
      );
      expect(
        report.confidenceDistribution['confidenceScore']!.buckets['0.85-1.00'],
        0,
      );

      // Readability error must redact NIK digits in JSON/CSV outputs
      final jsonStr = report.toJsonString();
      expect(jsonStr, contains('[REDACTED_DIGITS]'));
      expect(jsonStr, isNot(contains('3171234567890123')));
      expect(jsonStr, isNot(contains('CONTOH LIMA')));
      expect(report.toSummaryCsv(), isNot(contains('3171234567890123')));
      expect(report.toPerSampleCsv(), isNot(contains('3171234567890123')));
    });
  });
}
