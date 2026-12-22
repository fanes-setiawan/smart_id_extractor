import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';

/// Experiment-only helper for exporting ML Kit KTP OCR results into the
/// `experiments/tiny_ocr_corrector/dataset/ocr_results/<doc_id>.json` schema.
///
/// SECURITY:
/// - `nik` is explicitly excluded from the exported JSON.
/// - Does NOT modify `smart_id_extractor` production code, UI, or public API.
class ExperimentOcrExport {
  ExperimentOcrExport._();

  /// Formats [model] into the 15-field `ocr_results` JSON map (no `nik`).
  static Map<String, dynamic> toOcrResultJson({
    required String docId,
    required KtpModel model,
  }) {
    return {
      'doc_id': docId,
      'ocr_engine': 'google_mlkit_text_recognition',
      'fields': {
        'name': model.name ?? '',
        'placeBirth': model.placeBirth ?? '',
        'birthDay': model.birthDay ?? '',
        'gender': model.gender ?? '',
        'address': model.address ?? '',
        'rt': model.rt ?? '',
        'rw': model.rw ?? '',
        'province': model.province ?? '',
        'city': model.city ?? '',
        'district': model.district ?? '',
        'subDistrict': model.subDistrict ?? '',
        'religion': model.religion ?? '',
        'marital': model.marital ?? '',
        'occupation': model.occupation ?? '',
        'nationality': model.nationality ?? '',
      },
    };
  }

  /// Writes `<docId>.json` into the app's documents directory under
  /// `tiny_ocr_corrector/ocr_results/` (can be pulled via `adb pull`).
  static Future<File> saveOcrResult({
    required String docId,
    required KtpModel model,
  }) async {
    final baseDir = await getApplicationDocumentsDirectory();
    final outDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}tiny_ocr_corrector'
      '${Platform.pathSeparator}ocr_results',
    );
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }
    final outFile = File('${outDir.path}${Platform.pathSeparator}$docId.json');
    const encoder = JsonEncoder.withIndent('  ');
    await outFile.writeAsString(
      encoder.convert(toOcrResultJson(docId: docId, model: model)),
    );
    return outFile;
  }
}
