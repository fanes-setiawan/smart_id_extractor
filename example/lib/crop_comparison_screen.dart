import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/ocr.dart';

import '../../benchmark/ktp_crop_prototypes.dart';
import '../../benchmark/ktp_crop_quality_scorer.dart';

/// Temporary experiment screen in `example/` for side-by-side visual comparison
/// of old vs candidate Face Photo Crop and KTP Document Crop.
///
/// Does NOT modify `lib/` or production UI.
class CropComparisonScreen extends StatefulWidget {
  const CropComparisonScreen({super.key});

  @override
  State<CropComparisonScreen> createState() => _CropComparisonScreenState();
}

class _CropComparisonScreenState extends State<CropComparisonScreen> {
  final ImagePicker _picker = ImagePicker();
  File? _inputImage;
  bool _running = false;

  File? _oldFace;
  int _oldFaceMs = 0;
  String _oldFaceDim = '-';
  CropPrototypeResult? _newFace;

  File? _oldDoc;
  int _oldDocMs = 0;
  String _oldDocDim = '-';
  CropQualityScore? _oldDocScore;
  CropPrototypeResult? _newDoc;
  CropQualityScore? _newDocScore;

  Future<String> _dimOf(File? file) async {
    if (file == null) return '-';
    final decoded = await img.decodeImageFile(file.absolute.path);
    return decoded == null ? '?' : '${decoded.width}x${decoded.height}';
  }

  Future<void> _pickAndRun(ImageSource source) async {
    final picked = await _picker.pickImage(source: source);
    if (picked == null) return;
    final input = File(picked.path);

    setState(() {
      _inputImage = input;
      _running = true;
      _oldFace = null;
      _newFace = null;
      _oldDoc = null;
      _oldDocScore = null;
      _newDoc = null;
      _newDocScore = null;
    });

    // 1. Face Photo Crop (old vs candidate)
    final swOldFace = Stopwatch()..start();
    final oldFace = await KtpExtractor.cropKtpPhotoFile(input);
    swOldFace.stop();
    final oldFaceDim = await _dimOf(oldFace);

    final newFace =
        await FacePhotoCropPrototype.cropWithPaddingAndGuard(input);

    // 2. KTP Document Crop (old vs candidate)
    final swOldDoc = Stopwatch()..start();
    final oldDoc = await KtpExtractor.cropImageForKtp(input);
    swOldDoc.stop();
    final oldDocDim = await _dimOf(oldDoc);

    final newDoc =
        await KtpDocumentCropPrototype.cropWithBlurAndBoundaryGuard(input);

    // 3. Crop Quality Scoring (shared original OCR so comparisons are fair)
    final originalOcr = await recognizeFile(input);
    final oldDocScore = await KtpCropQualityScorer.score(
      croppedFile: oldDoc,
      originalFile: input,
      precomputedOriginalOcr: originalOcr,
    );
    final newDocScore = await KtpCropQualityScorer.score(
      croppedFile: newDoc.outputFile,
      originalFile: input,
      precomputedOriginalOcr: originalOcr,
    );

    if (!mounted) return;
    setState(() {
      _oldFace = oldFace;
      _oldFaceMs = swOldFace.elapsedMilliseconds;
      _oldFaceDim = oldFaceDim;
      _newFace = newFace;

      _oldDoc = oldDoc;
      _oldDocMs = swOldDoc.elapsedMilliseconds;
      _oldDocDim = oldDocDim;
      _oldDocScore = oldDocScore;
      _newDoc = newDoc;
      _newDocScore = newDocScore;
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Crop Comparison (Eksperimen)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed:
                      _running ? null : () => _pickAndRun(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Kamera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _running ? null : () => _pickAndRun(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Galeri'),
                ),
              ),
            ],
          ),
          if (_running) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_inputImage != null) ...[
            const SizedBox(height: 16),
            const Text(
              'Input',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Image.file(_inputImage!, height: 180, fit: BoxFit.contain),
          ],
          if (!_running && _newFace != null) ...[
            const SizedBox(height: 20),
            const Text(
              'Face Photo Crop (Lama vs Kandidat)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _ResultCard(
                    title: 'Lama',
                    file: _oldFace,
                    meta: '$_oldFaceDim • ${_oldFaceMs}ms',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ResultCard(
                    title: 'Kandidat',
                    file: _newFace!.outputFile,
                    meta:
                        '${_newFace!.outputResolution ?? "-"} • ${_newFace!.elapsedMs}ms'
                        '${_newFace!.usedFallback ? " • FALLBACK" : ""}',
                    note: _newFace!.note,
                  ),
                ),
              ],
            ),
          ],
          if (!_running && _newDoc != null) ...[
            const SizedBox(height: 20),
            const Text(
              'KTP Document Crop (Lama vs Kandidat)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _ResultCard(
                    title: 'Lama',
                    file: _oldDoc,
                    meta: '$_oldDocDim • ${_oldDocMs}ms',
                    score: _oldDocScore,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ResultCard(
                    title: 'Kandidat',
                    file: _newDoc!.outputFile,
                    meta:
                        '${_newDoc!.outputResolution ?? "-"} • ${_newDoc!.elapsedMs}ms'
                        '${_newDoc!.usedFallback ? " • FALLBACK" : ""}',
                    note: _newDoc!.note,
                    score: _newDocScore,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final String title;
  final File? file;
  final String meta;
  final String? note;
  final CropQualityScore? score;

  const _ResultCard({
    required this.title,
    required this.file,
    required this.meta,
    this.note,
    this.score,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            if (file != null)
              Image.file(file!, height: 140, fit: BoxFit.contain)
            else
              const SizedBox(
                height: 140,
                child: Center(child: Text('null / ditolak')),
              ),
            const SizedBox(height: 6),
            Text(meta, style: const TextStyle(fontSize: 12)),
            if (score != null) ...[
              const SizedBox(height: 6),
              Text(
                'Skor: ${score!.totalScore}/100 (${score!.status.name})'
                '${score!.needsFallback ? " • PERLU FALLBACK" : ""}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Ratio: ${score!.metrics['aspect_ratio'] ?? "-"} | '
                'Retensi: ${score!.metrics['text_retention'] ?? "-"} | '
                'VoL: ${score!.metrics['laplacian_variance'] ?? "-"} | '
                'Sudut: ${score!.metrics['boundary_completeness'] ?? "unvalidated"}',
                style: const TextStyle(fontSize: 10),
              ),
              if (score!.reasons.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  score!.reasons.join(' '),
                  style: const TextStyle(fontSize: 10, color: Colors.black54),
                ),
              ],
            ],
            if (note != null) ...[
              const SizedBox(height: 4),
              Text(note!, style: const TextStyle(fontSize: 11)),
            ],
          ],
        ),
      ),
    );
  }
}
