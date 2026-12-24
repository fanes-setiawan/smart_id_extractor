import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../benchmark/ktp_dataset_evaluator.dart';

/// Real-device ML Kit / VisionKit dataset evaluation runner.
///
/// Mode 1 (local pushed dataset directory on device, e.g. 30-50 photos):
///   flutter test integration_test/ktp_dataset_evaluation_test.dart \
///     -d <device_serial> \
///     --dart-define=KTP_DATASET_DIR=/sdcard/Android/data/id.co.smartextract.ktp_extractor_example/files/ktp_eval
///
/// Mode 2 (smoke test with runtime-injected base64 manifest + bundled example assets):
///   flutter test integration_test/ktp_dataset_evaluation_test.dart \
///     -d <device_serial> \
///     --dart-define=KTP_MANIFEST_B64=<base64_json>
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const datasetDirPath = String.fromEnvironment(
    'KTP_DATASET_DIR',
    defaultValue:
        '/sdcard/Android/data/id.co.smartextract.ktp_extractor_example/files/ktp_smoke',
  );
  const manifestName = String.fromEnvironment(
    'KTP_MANIFEST_NAME',
    defaultValue: 'ktp_evaluation_ground_truth.json',
  );
  const manifestB64 = String.fromEnvironment('KTP_MANIFEST_B64');

  testWidgets('runs KtpDatasetEvaluator with production ML Kit pipeline',
      (tester) async {
    Directory? tempStageDir;
    late File manifestFile;
    late Directory outputDir;

    try {
      if (manifestB64.isNotEmpty) {
        tempStageDir =
            await Directory.systemTemp.createTemp('ktp_smoke_eval_');
        final imagesDir = Directory('${tempStageDir.path}/images');
        await imagesDir.create(recursive: true);

        final manifestJsonStr = utf8.decode(base64Decode(manifestB64));
        final decoded = jsonDecode(manifestJsonStr) as Map<String, dynamic>;
        final rawSamples = decoded['samples'] as List<dynamic>? ?? const [];
        for (final entry in rawSamples) {
          final relFile =
              (entry as Map<String, dynamic>)['file']?.toString() ?? '';
          if (relFile.isEmpty) continue;
          final byteData = await rootBundle.load('assets/$relFile');
          final targetFile = File('${tempStageDir.path}/$relFile');
          await targetFile.parent.create(recursive: true);
          await targetFile.writeAsBytes(
            byteData.buffer
                .asUint8List(byteData.offsetInBytes, byteData.lengthInBytes),
          );
        }

        manifestFile = File('${tempStageDir.path}/$manifestName');
        await manifestFile.writeAsString(manifestJsonStr);
        outputDir = Directory('${tempStageDir.path}/reports');
      } else {
        manifestFile = File('$datasetDirPath/$manifestName');
        outputDir = Directory('$datasetDirPath/reports');
      }

      expect(
        manifestFile.existsSync(),
        isTrue,
        reason: 'Manifest not found on device at ${manifestFile.path}',
      );

      final report = await KtpDatasetEvaluator.runFromManifest(
        manifestFile,
        outputDir: outputDir,
      );

      expect(report.totalSamples, greaterThan(0));
      expect(
          File('${outputDir.path}/ktp_evaluation_report.json').existsSync(),
          isTrue);
      expect(
          File('${outputDir.path}/ktp_evaluation_summary.csv').existsSync(),
          isTrue);
      expect(
          File('${outputDir.path}/ktp_evaluation_samples.csv').existsSync(),
          isTrue);

      // Log ONLY anonymized reports (never raw PII)
      // ignore: avoid_print
      print('KTP_EVAL_REPORT_JSON_BEGIN');
      // ignore: avoid_print
      print(report.toJsonString());
      // ignore: avoid_print
      print('KTP_EVAL_REPORT_JSON_END');
      // ignore: avoid_print
      print('KTP_EVAL_SUMMARY_CSV_BEGIN');
      // ignore: avoid_print
      print(report.toSummaryCsv());
      // ignore: avoid_print
      print('KTP_EVAL_SUMMARY_CSV_END');
      // ignore: avoid_print
      print('KTP_EVAL_SAMPLES_CSV_BEGIN');
      // ignore: avoid_print
      print(report.toPerSampleCsv());
      // ignore: avoid_print
      print('KTP_EVAL_SAMPLES_CSV_END');
    } finally {
      if (tempStageDir != null && await tempStageDir.exists()) {
        await tempStageDir.delete(recursive: true);
      }
    }
  });
}
