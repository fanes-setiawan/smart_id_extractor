import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/utils.dart';

/// Visual Crop Validation & OCR Pipeline Debugging Screen (`KTP Processing Inspector`).
///
/// Inspects every real intermediate stage produced by `KtpExtractor.extractKtpWithPipeline`
/// locally without modifying detection, crop, perspective correction, or OCR logic
/// and without transmitting any KTP images over the network.
class KtpProcessingInspectorScreen extends StatefulWidget {
  final KtpExtractionPipelineResult? initialResult;

  const KtpProcessingInspectorScreen({
    super.key,
    this.initialResult,
  });

  @override
  State<KtpProcessingInspectorScreen> createState() =>
      _KtpProcessingInspectorScreenState();
}

class _KtpProcessingInspectorScreenState
    extends State<KtpProcessingInspectorScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _isRunning = false;
  KtpExtractionPipelineResult? _result;
  String? _origRawDims;
  String? _savedDumpPath;
  String? _errorText;
  bool _showRawText = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialResult != null) {
      _result = widget.initialResult;
      _loadOriginalDims(widget.initialResult!.cropResult.inputFile);
    }
  }

  Future<void> _loadOriginalDims(File inputFile) async {
    try {
      final decoded = await img.decodeImageFile(inputFile.absolute.path);
      if (mounted && decoded != null) {
        setState(() {
          _origRawDims = '${decoded.width} x ${decoded.height}';
        });
      }
    } catch (_) {}
  }

  Future<void> _runInspectorOnFile(File file) async {
    setState(() {
      _isRunning = true;
      _savedDumpPath = null;
      _errorText = null;
      _origRawDims = null;
    });

    try {
      final decodedOrig = await img.decodeImageFile(file.absolute.path);
      final rawDims = decodedOrig != null
          ? '${decodedOrig.width} x ${decodedOrig.height}'
          : '-';

      final pipelineResult = await KtpExtractor.extractKtpWithPipeline(
        file,
        options: const KtpValidationOptions(strictReadability: false),
        collectDebugImages: true,
      );

      if (!mounted) return;
      setState(() {
        _result = pipelineResult;
        _origRawDims = rawDims;
        _isRunning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunning = false;
        _errorText = 'Gagal memproses KTP: $e';
      });
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 100,
      );
      if (picked == null) return;
      await _runInspectorOnFile(File(picked.path));
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = 'Gagal memilih gambar: $e');
    }
  }

  Future<void> _openInAppCamera() async {
    final KtpCameraResult? camResult = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const KtpCameraScreen(
          autoCapture: false,
        ),
      ),
    );
    if (camResult != null && mounted) {
      await _runInspectorOnFile(camResult.imageFile);
    }
  }

  Future<void> _pickSampleAsset() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = manifest.listAssets().where((p) {
      final lower = p.toLowerCase();
      return lower.contains('ktp');
    }).toList();

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Pilih Sample KTP',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              if (assets.isEmpty)
                const Text('Tidak ada asset sample KTP.')
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.55,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final asset in assets)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: InkWell(
                              onTap: () async {
                                Navigator.of(ctx).pop();
                                final path = await getAssetPath(asset);
                                await _runInspectorOnFile(File(path));
                              },
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.asset(asset),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _retestWithRotation(int angleDeg) async {
    final res = _result;
    if (res == null || _isRunning) return;
    setState(() => _isRunning = true);
    try {
      final File? rotated = angleDeg == 0
          ? res.cropResult.inputFile
          : await DocumentCropper.createRotatedCopy(
              res.cropResult.inputFile,
              angleDeg,
            );
      if (rotated != null) {
        await _runInspectorOnFile(rotated);
      } else {
        setState(() => _isRunning = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunning = false;
        _errorText = 'Gagal memutar gambar $angleDeg°: $e';
      });
    }
  }

  Future<void> _saveIntermediateBundle() async {
    final res = _result;
    if (res == null) return;

    try {
      final Directory baseDir = await getApplicationDocumentsDirectory();
      final int ts = DateTime.now().millisecondsSinceEpoch;
      final Directory dumpDir =
          Directory('${baseDir.path}/ktp_inspector_dumps/run_$ts');
      await dumpDir.create(recursive: true);

      final crop = res.cropResult;
      await crop.inputFile.copy('${dumpDir.path}/1_original.jpg');

      final File normFile = crop.normalizedFile ?? crop.inputFile;
      await normFile.copy('${dumpDir.path}/2_normalized.jpg');

      // Burn detected quadrilateral onto normalized image copy for offline inspection
      final decodedNorm = await img.decodeImageFile(normFile.absolute.path);
      if (decodedNorm != null) {
        final overlayImg = img.Image.from(decodedNorm);
        if (crop.corners != null) {
          final c = crop.corners!;
          final green = img.ColorRgb8(16, 220, 120);
          final yellow = img.ColorRgb8(255, 214, 0);
          final pts = [c.topLeft, c.topRight, c.bottomRight, c.bottomLeft];
          for (int i = 0; i < 4; i++) {
            final a = pts[i];
            final b = pts[(i + 1) % 4];
            img.drawLine(
              overlayImg,
              x1: a.dx.round(),
              y1: a.dy.round(),
              x2: b.dx.round(),
              y2: b.dy.round(),
              color: green,
              thickness: 5,
            );
            img.fillCircle(
              overlayImg,
              x: a.dx.round(),
              y: a.dy.round(),
              radius: 12,
              color: yellow,
            );
          }
        }
        await File('${dumpDir.path}/3_quad_overlay.jpg')
            .writeAsBytes(img.encodeJpg(overlayImg, quality: 92));
      }

      if (crop.croppedFile != null && await crop.croppedFile!.exists()) {
        await crop.croppedFile!.copy('${dumpDir.path}/4_rectified_crop.jpg');
      }

      if (await res.ocrInputFile.exists()) {
        await res.ocrInputFile.copy('${dumpDir.path}/5_final_ocr_input.jpg');
      }

      final Map<String, dynamic> report = {
        'timestamp': DateTime.now().toIso8601String(),
        'metadata': {
          'detected': crop.detected,
          'confidence': crop.confidence,
          'method': crop.method,
          'cropOrientationDegrees': crop.orientationDegrees,
          'selectedOrientationDegrees': res.selectedOrientationDegrees,
          'isAlreadyTightlyCropped': crop.isAlreadyTightlyCropped,
          'originalDimensions': _origRawDims,
          'normalizedWidth': crop.sourceWidth,
          'normalizedHeight': crop.sourceHeight,
          'croppedWidth': crop.croppedWidth,
          'croppedHeight': crop.croppedHeight,
          'ocrInputWidth': res.ocrInputWidth,
          'ocrInputHeight': res.ocrInputHeight,
          'cropStatus': crop.statusMessage,
          'fallbackReason': crop.fallbackReason,
          'orientationDecisionNote': res.orientationDecisionNote,
          'cropDurationMs': crop.cropDurationMs,
          'ocrDurationMs': res.ocrDurationMs,
          'totalDurationMs': res.totalDurationMs,
          'corners': crop.corners == null
              ? null
              : {
                  'topLeft': [
                    crop.corners!.topLeft.dx,
                    crop.corners!.topLeft.dy
                  ],
                  'topRight': [
                    crop.corners!.topRight.dx,
                    crop.corners!.topRight.dy
                  ],
                  'bottomRight': [
                    crop.corners!.bottomRight.dx,
                    crop.corners!.bottomRight.dy
                  ],
                  'bottomLeft': [
                    crop.corners!.bottomLeft.dx,
                    crop.corners!.bottomLeft.dy
                  ],
                },
        },
        'statuses': {
          'documentDetectionStatus': res.documentDetectionStatus.name,
          'documentExtractionStatus': res.documentExtractionStatus.name,
          'dataValidationStatus': res.dataValidationStatus.name,
        },
        'readability': {
          'isValid': res.readability.isValid,
          'errorMessage': res.readability.errorMessage,
          'unreadableFields': res.readability.unreadableFields,
        },
        'ocrResult': {
          'nik': res.ktpModel.nik,
          'name': res.ktpModel.name,
          'placeBirth': res.ktpModel.placeBirth,
          'birthDay': res.ktpModel.birthDay,
          'gender': res.ktpModel.gender,
          'address': res.ktpModel.address,
          'rt': res.ktpModel.rt,
          'rw': res.ktpModel.rw,
          'subDistrict': res.ktpModel.subDistrict,
          'district': res.ktpModel.district,
          'city': res.ktpModel.city,
          'province': res.ktpModel.province,
          'religion': res.ktpModel.religion,
          'marital': res.ktpModel.marital,
          'occupation': res.ktpModel.occupation,
          'nationality': res.ktpModel.nationality,
          'validUntil': res.ktpModel.validUntil,
          'isStructurallyValid': res.ktpModel.isStructurallyValid,
          'isDukcapilReady': res.ktpModel.isDukcapilReady,
          'fieldsNeedingVerification': res.ktpModel.fieldsNeedingVerification,
          'fieldConfidences': res.ktpModel.fieldConfidences,
          'validationNotes': res.ktpModel.validationNotes,
          'confidenceScore': res.ktpModel.confidenceScore,
          'pipelineConfidence': res.ktpModel.pipelineConfidence,
          'textConfidence': res.ktpModel.textConfidence,
          'fieldValidationConfidence': res.ktpModel.fieldValidationConfidence,
          'addressMatchConfidence': res.ktpModel.addressMatchConfidence,
        },
      };

      await File('${dumpDir.path}/6_inspector_report.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );

      if (!mounted) return;
      setState(() => _savedDumpPath = dumpDir.path);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text('Intermediate bundle tersimpan di:\n${dumpDir.path}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan bundle lokal: $e')),
      );
    }
  }

  void _openFullImageViewer({
    required String title,
    required File file,
    CardCorners? corners,
    double? imageW,
    double? imageH,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 6.0,
                child: corners != null &&
                        imageW != null &&
                        imageH != null &&
                        imageW > 0 &&
                        imageH > 0
                    ? AspectRatio(
                        aspectRatio: imageW / imageH,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.file(file, fit: BoxFit.fill),
                            CustomPaint(
                              painter: _QuadOverlayPainter(
                                corners: corners,
                                sourceWidth: imageW,
                                sourceHeight: imageH,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Image.file(file, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 40,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  IconButton(
                    icon:
                        const Icon(Icons.close, color: Colors.white, size: 28),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final crop = res?.cropResult;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(
        title: const Text('KTP Processing Inspector'),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        actions: [
          if (res != null)
            IconButton(
              tooltip: 'Simpan Intermediate Images Lokal',
              icon: const Icon(Icons.save_alt_rounded),
              onPressed: _saveIntermediateBundle,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _buildInputBar(),
          if (_isRunning) ...[
            const SizedBox(height: 16),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Row(
                  children: [
                    CircularProgressIndicator(strokeWidth: 2.5),
                    SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        'Menjalankan DETECT → CROP → ORIENTATION → OCR → EXTRACTION...',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFFFEF2F2),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _errorText!,
                  style: const TextStyle(color: Color(0xFFB91C1C)),
                ),
              ),
            ),
          ],
          if (res != null && crop != null && !_isRunning) ...[
            const SizedBox(height: 12),
            _buildRotationQuickTestBar(),
            const SizedBox(height: 12),
            _buildMetadataCard(res, crop),
            if (_savedDumpPath != null) ...[
              const SizedBox(height: 10),
              Card(
                color: const Color(0xFFECFDF5),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Bundle Lokal Tersimpan (Tanpa Upload Server)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF065F46),
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        _savedDumpPath!,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: Color(0xFF047857),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _saveIntermediateBundle,
                icon: const Icon(Icons.folder_copy_outlined),
                label:
                    const Text('Simpan 5 Intermediate Images + Report Lokal'),
              ),
            ),
            const SizedBox(height: 14),
            _buildImageStageCard(
              stepLabel: '1. Original Image',
              subtitle: 'Input mentah sebelum EXIF / crop • $_origRawDims',
              file: crop.inputFile,
            ),
            _buildImageStageCard(
              stepLabel: '2. Normalized Image (Post-EXIF)',
              subtitle: crop.normalizedFile != null
                  ? 'Setelah bakeOrientation • ${crop.sourceWidth ?? "?"} x ${crop.sourceHeight ?? "?"}'
                  : 'Memakai input original • ${crop.sourceWidth ?? "?"} x ${crop.sourceHeight ?? "?"}',
              file: crop.normalizedFile ?? crop.inputFile,
            ),
            _buildQuadOverlayStageCard(crop),
            _buildRectifiedStageCard(crop),
            _buildImageStageCard(
              stepLabel: '5. Final OCR Input (Upright)',
              subtitle:
                  'Input final ke ML Kit OCR • ${res.ocrInputWidth ?? "?"} x ${res.ocrInputHeight ?? "?"} • Orientasi ${res.selectedOrientationDegrees}°',
              file: res.ocrInputFile,
              highlightBorderColor: const Color(0xFF2563EB),
            ),
            _buildOcrResultCard(res),
          ],
          if (res == null && !_isRunning)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  'Pilih foto KTP dari Galeri, Kamera HP, Kamera App, atau Sample\nuntuk memeriksa seluruh gambar intermediate & metadata.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Sumber Foto KTP Aktual',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      _isRunning ? null : () => _pickImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Galeri'),
                ),
                OutlinedButton.icon(
                  onPressed:
                      _isRunning ? null : () => _pickImage(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Kamera HP'),
                ),
                OutlinedButton.icon(
                  onPressed: _isRunning ? null : _openInAppCamera,
                  icon: const Icon(Icons.crop_free_rounded, size: 18),
                  label: const Text('Kamera App'),
                ),
                OutlinedButton.icon(
                  onPressed: _isRunning ? null : _pickSampleAsset,
                  icon: const Icon(Icons.image_search_outlined, size: 18),
                  label: const Text('Sample'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRotationQuickTestBar() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Uji Orientasi Dari Foto Ini (Tanpa Ubah Algoritma)',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final deg in [90, 180, 270])
                  ActionChip(
                    label: Text('Putar Input $deg°'),
                    onPressed:
                        _isRunning ? null : () => _retestWithRotation(deg),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataCard(
    KtpExtractionPipelineResult res,
    KtpCropResult crop,
  ) {
    Widget row(String k, String v, {Color? valueColor}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 148,
              child: Text(
                k,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF475569),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Text(
                v,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: valueColor ?? const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Pipeline Metadata',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: crop.detected
                        ? const Color(0xFFDCFCE7)
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    crop.detected ? 'DETECTED: TRUE' : 'DETECTED: FALSE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: crop.detected
                          ? const Color(0xFF166534)
                          : const Color(0xFF92400E),
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 16),
            row('detected', '${crop.detected}'),
            row(
              'confidence',
              '${(crop.confidence * 100).toStringAsFixed(1)}%',
            ),
            row('method', crop.method),
            row(
              'orientationDegrees',
              'crop: ${crop.orientationDegrees}° | final OCR: ${res.selectedOrientationDegrees}°',
            ),
            row(
              'original dims',
              _origRawDims ?? '-',
            ),
            row(
              'normalized dims',
              crop.sourceWidth != null
                  ? '${crop.sourceWidth} x ${crop.sourceHeight}'
                  : '-',
            ),
            row(
              'rectified crop dims',
              crop.croppedWidth != null
                  ? '${crop.croppedWidth} x ${crop.croppedHeight}'
                  : '-',
            ),
            row(
              'final OCR input dims',
              res.ocrInputWidth != null
                  ? '${res.ocrInputWidth} x ${res.ocrInputHeight}'
                  : '-',
            ),
            row(
              'crop status',
              crop.statusMessage ??
                  (crop.isAlreadyTightlyCropped ? 'already_cropped_id1' : '-'),
            ),
            row(
              'processing duration',
              'Crop: ${crop.cropDurationMs} ms | OCR: ${res.ocrDurationMs} ms | Total: ${res.totalDurationMs} ms',
            ),
            row(
              'fallback reason',
              crop.fallbackReason ?? '-',
              valueColor: crop.fallbackReason != null
                  ? const Color(0xFFB45309)
                  : const Color(0xFF475569),
            ),
            if (res.orientationDecisionNote != null &&
                res.orientationDecisionNote!.isNotEmpty)
              row('orientation note', res.orientationDecisionNote!),
          ],
        ),
      ),
    );
  }

  Widget _buildImageStageCard({
    required String stepLabel,
    required String subtitle,
    required File file,
    Color? highlightBorderColor,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: highlightBorderColor != null
            ? BorderSide(color: highlightBorderColor, width: 1.5)
            : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              stepLabel,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _openFullImageViewer(title: stepLabel, file: file),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    width: double.infinity,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ketuk gambar untuk zoom full-screen',
              style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuadOverlayStageCard(KtpCropResult crop) {
    final File baseFile = crop.normalizedFile ?? crop.inputFile;
    final double? srcW = crop.sourceWidth?.toDouble();
    final double? srcH = crop.sourceHeight?.toDouble();
    final corners = crop.corners;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '3. Detected Quadrilateral (4-Corner Overlay)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
            ),
            const SizedBox(height: 2),
            Text(
              corners != null
                  ? 'TL(${corners.topLeft.dx.round()},${corners.topLeft.dy.round()}) '
                      'TR(${corners.topRight.dx.round()},${corners.topRight.dy.round()}) '
                      'BR(${corners.bottomRight.dx.round()},${corners.bottomRight.dy.round()}) '
                      'BL(${corners.bottomLeft.dx.round()},${corners.bottomLeft.dy.round()})'
                  : 'Tidak ada polygon 4 sudut (${crop.method})',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _openFullImageViewer(
                title: '3. Detected Quadrilateral Overlay',
                file: baseFile,
                corners: corners,
                imageW: srcW,
                imageH: srcH,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: Center(
                    child: (corners != null &&
                            srcW != null &&
                            srcH != null &&
                            srcW > 0 &&
                            srcH > 0)
                        ? AspectRatio(
                            aspectRatio: srcW / srcH,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(baseFile, fit: BoxFit.fill),
                                CustomPaint(
                                  painter: _QuadOverlayPainter(
                                    corners: corners,
                                    sourceWidth: srcW,
                                    sourceHeight: srcH,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Image.file(baseFile, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRectifiedStageCard(KtpCropResult crop) {
    if (crop.croppedFile == null) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        color: crop.isAlreadyTightlyCropped
            ? const Color(0xFFEFF6FF)
            : const Color(0xFFFFFBEB),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '4. Rectified Crop',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
              const SizedBox(height: 4),
              Text(
                crop.isAlreadyTightlyCropped
                    ? 'Tidak membuat file crop baru karena input sudah memenuhi rasio ID-1 (already_cropped_id1). Gambar asli diteruskan.'
                    : 'Rectified crop tidak dibuat (${crop.fallbackReason ?? crop.method}). Pipeline mempertahankan original image sebagai fallback.',
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
            ],
          ),
        ),
      );
    }

    return _buildImageStageCard(
      stepLabel: '4. Rectified Crop (ID-1 1.5858:1)',
      subtitle:
          'Hasil perspective transform + padding • ${crop.croppedWidth ?? "?"} x ${crop.croppedHeight ?? "?"}',
      file: crop.croppedFile!,
      highlightBorderColor: const Color(0xFF10B981),
    );
  }

  Widget _buildOcrResultCard(KtpExtractionPipelineResult res) {
    final m = res.ktpModel;
    final List<MapEntry<String, String?>> fields = [
      MapEntry('NIK', m.nik),
      MapEntry('Nama', m.name),
      MapEntry('Tempat Lahir', m.placeBirth),
      MapEntry('Tanggal Lahir', m.birthDay),
      MapEntry('Jenis Kelamin', m.gender),
      MapEntry('Alamat', m.address),
      MapEntry(
        'RT / RW',
        (m.rt != null || m.rw != null)
            ? '${m.rt ?? "-"} / ${m.rw ?? "-"}'
            : null,
      ),
      MapEntry('Kel / Desa', m.subDistrict),
      MapEntry('Kecamatan', m.district),
      MapEntry('Kab / Kota', m.city),
      MapEntry('Provinsi', m.province),
      MapEntry('Agama', m.religion),
      MapEntry('Status Perkawinan', m.marital),
      MapEntry('Pekerjaan', m.occupation),
      MapEntry('Kewarganegaraan', m.nationality),
      MapEntry('Berlaku Hingga', m.validUntil),
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 24),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '6. OCR Result & Readiness',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _statusChip(
                  '1. Detect: ${res.documentDetectionStatus.name}',
                  res.documentDetectionStatus !=
                      KtpDocumentDetectionStatus.fallbackOriginal,
                ),
                _statusChip(
                  '2. Extract: ${res.documentExtractionStatus.name}',
                  res.hasExtractedData,
                ),
                _statusChip(
                  '3. Validate: ${res.dataValidationStatus.name}',
                  res.dataValidationStatus ==
                      KtpDataValidationStatus.readyForDukcapil,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _statusChip(
                  'Structurally Valid: ${m.isStructurallyValid}',
                  m.isStructurallyValid,
                ),
                _statusChip(
                  'Dukcapil Ready: ${m.isDukcapilReady}',
                  m.isDukcapilReady,
                ),
                _statusChip(
                  'Readability: ${res.readability.isValid}',
                  res.readability.isValid,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Conf -> Aggregate: ${(m.confidenceScore * 100).toStringAsFixed(0)}% | '
              'Pipeline: ${(m.pipelineConfidence * 100).toStringAsFixed(0)}% | '
              'Text: ${(m.textConfidence * 100).toStringAsFixed(0)}% | '
              'FieldVal: ${(m.fieldValidationConfidence * 100).toStringAsFixed(0)}% | '
              'AddrMatch: ${(m.addressMatchConfidence * 100).toStringAsFixed(0)}%',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
            ),
            if (m.fieldsNeedingVerification.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Needs Verification: ${m.fieldsNeedingVerification.join(', ')}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFFB45309),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const Divider(height: 16),
            for (final entry in fields)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 132,
                      child: Text(
                        entry.key,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        (entry.value == null || entry.value!.isEmpty)
                            ? '-'
                            : entry.value!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: (entry.value == null || entry.value!.isEmpty)
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => setState(() => _showRawText = !_showRawText),
              icon: Icon(
                _showRawText ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
              label:
                  Text(_showRawText ? 'Sembunyikan Raw OCR' : 'Lihat Raw OCR'),
            ),
            if (_showRawText)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  m.rawText ?? '-',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _statusChip(String label, bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFDCFCE7) : const Color(0xFFFEE2E2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: ok ? const Color(0xFF166534) : const Color(0xFF991B1B),
        ),
      ),
    );
  }
}

class _QuadOverlayPainter extends CustomPainter {
  final CardCorners corners;
  final double sourceWidth;
  final double sourceHeight;

  const _QuadOverlayPainter({
    required this.corners,
    required this.sourceWidth,
    required this.sourceHeight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / sourceWidth;
    final double sy = size.height / sourceHeight;

    Offset mapPt(Offset p) => Offset(p.dx * sx, p.dy * sy);

    final tl = mapPt(corners.topLeft);
    final tr = mapPt(corners.topRight);
    final br = mapPt(corners.bottomRight);
    final bl = mapPt(corners.bottomLeft);

    final path = Path()
      ..moveTo(tl.dx, tl.dy)
      ..lineTo(tr.dx, tr.dy)
      ..lineTo(br.dx, br.dy)
      ..lineTo(bl.dx, bl.dy)
      ..close();

    // Subtle shaded exterior scrim so detected card quad stands out
    final outer = Path()..addRect(Offset.zero & size);
    final scrim = Path.combine(PathOperation.difference, outer, path);
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );

    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF10B981)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );

    final dotPaint = Paint()..color = const Color(0xFFFACC15);
    final labels = [('TL', tl), ('TR', tr), ('BR', br), ('BL', bl)];
    for (final (label, pt) in labels) {
      canvas.drawCircle(pt, 6.0, dotPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.bold,
            backgroundColor: Color(0xCC0F172A),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pt + const Offset(6, -12));
    }
  }

  @override
  bool shouldRepaint(covariant _QuadOverlayPainter oldDelegate) {
    return oldDelegate.corners != corners ||
        oldDelegate.sourceWidth != sourceWidth ||
        oldDelegate.sourceHeight != sourceHeight;
  }
}
