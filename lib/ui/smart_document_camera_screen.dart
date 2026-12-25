// ignore_for_file: deprecated_member_use

import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:smart_id_extractor/ktp_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/camera_lifecycle_coordinator.dart';
import 'package:smart_id_extractor/utils/ktp_live_tracker.dart';
import 'package:smart_id_extractor/utils/ktp_quality_diagnostics.dart';
import 'package:smart_id_extractor/utils/utils.dart';
import 'package:smart_id_extractor/utils/kk_extractor_helper.dart';
import 'package:smart_id_extractor/utils/surat_sehat_extractor_helper.dart';

/// Comprehensive multi-document camera verification screen.
///
/// Supports:
/// - Any [SmartDocumentType]: [SmartDocumentType.ktp], [SmartDocumentType.kartuKeluarga], or [SmartDocumentType.suratSehat].
/// - Unique dynamic OCR validation per document type.
/// - Document-specific viewfinders, watermarks, aspect ratios, subtitles, and guidelines.
/// - Top Stepper header bar (`TAHAPAN BERKAS`) with optional step completion indicators.
/// - Gallery picker button (can be toggled or customized).
/// - Bottom submit button ("Kirim" / "Kirim & Selesaikan Verifikasi"), configurable via [showSubmitButton].
/// - Live camera preview, flash toggle, and camera lens switcher.
class SmartDocumentCameraScreen extends StatefulWidget {
  /// The document type to be scanned and validated.
  final SmartDocumentType documentType;

  /// Custom screen header title. Defaults to `documentType.defaultTitle`.
  final String? headerTitle;

  /// Whether to show the top stepper progress header.
  /// Defaults to true.
  final bool showStepper;

  /// Current step number (1, 2, or 3). If omitted, inferred from [documentType].
  final int? currentStep;

  /// Set of completed steps for the stepper (e.g. `{1}` or `{1, 2}`).
  final Set<int> completedSteps;

  /// Callback when user taps a specific step in the stepper header.
  final ValueChanged<SmartDocumentType>? onStepTapped;

  /// Whether to show the gallery picker button. Defaults to true.
  final bool enableGallery;

  /// Whether to show the bottom "Kirim" / submit button. Defaults to true.
  final bool showSubmitButton;

  /// Custom label for the bottom submit button. If omitted, uses `documentType.submitButtonLabel`.
  final String? submitButtonLabel;

  /// Callback when user taps the bottom submit button.
  /// If provided, this callback is invoked. If null, the screen automatically returns the [SmartDocumentResult].
  final void Function(SmartDocumentResult result)? onSubmit;

  /// Custom guidelines title.
  final String? guidanceTitle;

  /// Custom guidelines bullet tips.
  final List<String>? guidanceTips;

  /// Custom KTP validation options (used only if [documentType] is [SmartDocumentType.ktp]).
  final KtpValidationOptions ktpOptions;

  /// Custom Kartu Keluarga validation options (used only if [documentType] is [SmartDocumentType.kartuKeluarga]).
  final KartuKeluargaValidationOptions kkOptions;

  /// Custom Surat Sehat validation options (used only if [documentType] is [SmartDocumentType.suratSehat]).
  final SuratSehatValidationOptions suratSehatOptions;

  /// Custom SIM validation options (used only if [documentType] is [SmartDocumentType.sim]).
  final SimValidationOptions simOptions;

  /// Custom loading / accent color. Defaults to #FD990F (orange).
  final Color accentColor;

  /// Custom icon or app logo to display inside the pill SnackBar.
  final Widget? snackBarIcon;

  /// Whether to show a secondary skip button ("Lewati / Tidak Punya SIM").
  final bool showSkipButton;

  /// Label for the skip button. Defaults to 'Lewati / Tidak Punya Dokumen'.
  final String? skipButtonLabel;

  /// Callback when user taps the skip button.
  final VoidCallback? onSkip;

  /// Whether to show the back chevron button in the top bar. Defaults to true.
  final bool showBackButton;

  /// Whether step 3 (SIM) is included in the stepper header. Defaults to true.
  final bool includeSimStep;

  /// Optional callback invoked when user taps the help link after repeated
  /// OCR validation failures (e.g. showing PIC/HR contact for damaged docs).
  final VoidCallback? onValidationHelp;

  /// Custom label for [onValidationHelp] link.
  final String? validationHelpLabel;

  const SmartDocumentCameraScreen({
    super.key,
    required this.documentType,
    this.headerTitle,
    this.showStepper = true,
    this.currentStep,
    this.completedSteps = const {},
    this.onStepTapped,
    this.enableGallery = true,
    this.showSubmitButton = true,
    this.submitButtonLabel,
    this.onSubmit,
    this.guidanceTitle,
    this.guidanceTips,
    this.ktpOptions = const KtpValidationOptions(),
    this.kkOptions = const KartuKeluargaValidationOptions(),
    this.suratSehatOptions = const SuratSehatValidationOptions(
      simpleKeywordMode: true,
    ),
    this.simOptions = const SimValidationOptions(),
    this.accentColor = const Color(0xFFFD990F),
    this.snackBarIcon,
    this.showSkipButton = false,
    this.skipButtonLabel,
    this.onSkip,
    this.showBackButton = true,
    this.includeSimStep = true,
    this.onValidationHelp,
    this.validationHelpLabel,
  });

  @override
  State<SmartDocumentCameraScreen> createState() =>
      _SmartDocumentCameraScreenState();
}

class _SmartDocumentCameraScreenState extends State<SmartDocumentCameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _cameraIndex = -1;
  FlashMode _flashMode = FlashMode.off;

  bool _isInitializingCamera = false;
  bool _isProcessing = false;
  bool _isDisposed = false;
  int _scanEpoch = 0;
  bool _cameraPermissionDenied = false;
  bool _cameraPermissionPermanentlyDenied = false;
  bool _cameraInitFailed = false;
  int _cameraInitRetryCount = 0;

  File? _capturedImageFile;
  SmartDocumentResult? _latestResult;
  bool _isGuidanceExpanded = false;
  int _consecutiveValidationFailures = 0;

  late AnimationController _laserAnimationController;
  late Animation<double> _laserAnimation;
  final KtpLiveTracker _liveTracker = KtpLiveTracker();
  Size _latestViewfinderSize = const Size(350, 221);
  Size _latestPreviewBoxSize = const Size(720, 1280);

  bool get _isLiveKtpTrackingEnabled =>
      widget.documentType == SmartDocumentType.ktp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _laserAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);

    _laserAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _laserAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    _initCamera();
  }

  Future<void> _requestCameraPermissionAndInit() async {
    final status = await Permission.camera.request();
    if (status.isGranted) {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = false;
          _cameraPermissionPermanentlyDenied = false;
        });
      }
      _initCamera(manualRetry: true);
    } else {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = true;
          _cameraPermissionPermanentlyDenied = status.isPermanentlyDenied;
        });
      }
    }
  }

  Future<void> _initCamera({bool manualRetry = false}) async {
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;

    if (manualRetry) {
      _cameraInitRetryCount = 0;
      if (mounted) {
        setState(() {
          _cameraInitFailed = false;
        });
      }
    }

    try {
      final status = await Permission.camera.request();
      if (status.isPermanentlyDenied) {
        if (mounted) {
          setState(() {
            _cameraPermissionDenied = true;
            _cameraPermissionPermanentlyDenied = true;
            _cameraInitFailed = false;
          });
        }
        return;
      } else if (!status.isGranted) {
        if (mounted) {
          setState(() {
            _cameraPermissionDenied = true;
            _cameraPermissionPermanentlyDenied = false;
            _cameraInitFailed = false;
          });
        }
        return;
      }

      if (mounted && (_cameraPermissionDenied || _cameraInitFailed)) {
        setState(() {
          _cameraPermissionDenied = false;
          _cameraPermissionPermanentlyDenied = false;
          _cameraInitFailed = false;
        });
      }

      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        _handleCameraInitFailure();
        return;
      }

      int selectedIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      if (selectedIdx == -1) selectedIdx = 0;
      await _startCameraController(selectedIdx);
    } catch (e) {
      _handleCameraInitFailure();
    } finally {
      _isInitializingCamera = false;
    }
  }

  void _handleCameraInitFailure() {
    _cameraInitRetryCount++;
    if (_cameraInitRetryCount < 3) {
      // Otomatis coba lagi dengan jeda 500ms hingga maksimal 3 kali percobaan
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted && !_isDisposed && _controller == null) {
          _initCamera();
        }
      });
    } else {
      // Setelah 3 kali gagal berturut-turut, baru tampilkan tombol "Coba Lagi"
      if (mounted) {
        setState(() {
          _cameraInitFailed = true;
        });
      }
    }
  }

  Future<void> _startCameraController(int cameraIndex) async {
    final oldController = _controller;
    _controller = null;
    if (mounted) {
      setState(() {});
    }
    await CameraLifecycleCoordinator.release(oldController);

    _cameraIndex = cameraIndex;
    final description = _cameras[cameraIndex];

    try {
      final controller = await CameraLifecycleCoordinator.openWithFallback(
        description: description,
        presets: const [
          ResolutionPreset.veryHigh,
          ResolutionPreset.high,
          ResolutionPreset.medium,
        ],
        enableAudio: false,
        imageFormatGroup: _isLiveKtpTrackingEnabled
            ? (Platform.isAndroid
                ? ImageFormatGroup.nv21
                : ImageFormatGroup.bgra8888)
            : ImageFormatGroup.jpeg,
        isAborted: () => !mounted || _isDisposed,
      );

      try {
        await controller.setFlashMode(_flashMode);
      } catch (_) {}
      try {
        await controller.setFocusMode(FocusMode.auto);
        await controller.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      if (mounted && !_isDisposed) {
        setState(() {
          _controller = controller;
          _cameraInitFailed = false;
          _cameraInitRetryCount = 0;
        });
        _startKtpImageStreamIfNeeded();
      } else {
        await CameraLifecycleCoordinator.release(controller);
      }
    } catch (e) {
      if (mounted && !_isDisposed) {
        _handleCameraInitFailure();
      }
    }
  }

  void _startKtpImageStreamIfNeeded() {
    if (!_isLiveKtpTrackingEnabled || _isDisposed) return;
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isStreamingImages ||
        _capturedImageFile != null ||
        _isProcessing ||
        _cameraIndex < 0 ||
        _cameraIndex >= _cameras.length) {
      return;
    }

    final CameraDescription activeCamera = _cameras[_cameraIndex];
    try {
      controller.startImageStream((CameraImage image) {
        if (_isDisposed ||
            !mounted ||
            _isProcessing ||
            _capturedImageFile != null ||
            _controller != controller) {
          return;
        }
        _liveTracker.processFrame(
          image: image,
          camera: activeCamera,
          deviceOrientation: controller.value.deviceOrientation,
          viewfinderSize: _latestViewfinderSize,
          previewBoxSize: _latestPreviewBoxSize,
        );
      });
    } catch (_) {}
  }

  Future<void> _stopKtpImageStream() async {
    _liveTracker.reset();
    final controller = _controller;
    if (controller != null &&
        controller.value.isInitialized &&
        controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> _toggleFlash() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    try {
      final newMode =
          _flashMode == FlashMode.off ? FlashMode.torch : FlashMode.off;
      await _controller!.setFlashMode(newMode);
      if (mounted) {
        setState(() {
          _flashMode = newMode;
        });
      }
    } catch (_) {}
  }

  Future<void> _switchCamera() async {
    if (_cameras.length <= 1) return;
    final nextIndex = (_cameraIndex + 1) % _cameras.length;
    await _startCameraController(nextIndex);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _liveTracker.reset();
      final ctrl = _controller;
      _controller = null;
      if (mounted) {
        setState(() {});
      }
      CameraLifecycleCoordinator.release(ctrl);
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && !_isInitializingCamera) {
        if (_cameraIndex >= 0 && _cameraIndex < _cameras.length) {
          _startCameraController(_cameraIndex);
        } else {
          _initCamera();
        }
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _laserAnimationController.dispose();
    _liveTracker.dispose();
    final ctrl = _controller;
    _controller = null;
    CameraLifecycleCoordinator.release(ctrl);
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Document Processing & Distinct OCR Validation
  // ---------------------------------------------------------------------------

  Size _viewfinderSize() {
    final double cardWidth = 350.w;
    final double cardHeight =
        widget.documentType == SmartDocumentType.suratSehat
            ? (cardWidth / 1.15).clamp(260.0, 300.0).h
            : (cardWidth / widget.documentType.aspectRatio);
    return Size(cardWidth, cardHeight);
  }

  Future<void> _captureFromCamera() async {
    if (_controller == null ||
        !_controller!.value.isInitialized ||
        _isProcessing) {
      return;
    }

    final int scanId = ++_scanEpoch;
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();

    try {
      setState(() {
        _isProcessing = true;
        _latestResult = null;
      });

      if (_isLiveKtpTrackingEnabled) {
        await _stopKtpImageStream();
        if (_controller == null ||
            !_controller!.value.isInitialized ||
            _isDisposed ||
            scanId != _scanEpoch) {
          if (mounted && scanId == _scanEpoch) {
            setState(() {
              _isProcessing = false;
            });
          }
          return;
        }
      }

      // Re-trigger focus before shutter for sharper close-up OCR
      try {
        await _controller!.setFocusMode(FocusMode.auto);
        await _controller!.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      final XFile xFile = await _controller!.takePicture();
      HapticFeedback.mediumImpact();
      final File rawFile = File(xFile.path);

      final Size vfSize = _viewfinderSize();
      final File? viewportCrop = await cropCameraViewport(
        imageFile: rawFile,
        screenSize: vfSize,
        viewportRect: Rect.fromLTWH(0, 0, vfSize.width, vfSize.height),
        bleedFraction: 0.10,
      );
      final File imageFile = viewportCrop ?? rawFile;

      if (mounted && scanId == _scanEpoch) {
        setState(() {
          _capturedImageFile = imageFile;
        });
      }

      await _processImage(
        imageFile,
        originalImage: rawFile,
        scanId: scanId,
      );
    } catch (e) {
      if (mounted && scanId == _scanEpoch) {
        setState(() {
          _isProcessing = false;
        });
        _startKtpImageStreamIfNeeded();
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (_isProcessing) return;
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    if (_isLiveKtpTrackingEnabled) {
      await _stopKtpImageStream();
    }
    int? scanId;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );
      if (picked == null) {
        _startKtpImageStreamIfNeeded();
        return;
      }

      scanId = ++_scanEpoch;
      final File imageFile = File(picked.path);
      if (mounted) {
        setState(() {
          _capturedImageFile = imageFile;
          _isProcessing = true;
          _latestResult = null;
        });
      }

      await _processImage(imageFile, scanId: scanId);
    } catch (e) {
      if (mounted && (scanId == null || scanId == _scanEpoch)) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _processImage(
    File imageFile, {
    File? originalImage,
    int? scanId,
  }) async {
    final int activeScanId = scanId ?? _scanEpoch;
    try {
      SmartDocumentResult result;

      switch (widget.documentType) {
        case SmartDocumentType.ktp:
          result = await _processKtp(
            imageFile,
            originalImage: originalImage,
            source: originalImage != null ? 'camera' : 'gallery',
          );
          break;
        case SmartDocumentType.sim:
          result = await _processSim(imageFile);
          break;
        case SmartDocumentType.kartuKeluarga:
          result = await _processKartuKeluarga(imageFile);
          break;
        case SmartDocumentType.suratSehat:
          result = await _processSuratSehat(imageFile);
          break;
      }

      if (!mounted || _isDisposed || activeScanId != _scanEpoch) return;

      setState(() {
        _isProcessing = false;
        _latestResult = result;
        if (result.isValid) {
          _consecutiveValidationFailures = 0;
        } else {
          _consecutiveValidationFailures++;
        }
        // Update viewfinder image to the cropped document so user sees the clean crop preview
        _capturedImageFile = result.imageFile;
      });

      // If submit button is hidden, immediately return result to caller.
      // When submit button is shown, _buildValidationErrorBanner displays the error
      // cleanly above the button so a floating SnackBar will not cover it.
      if (!widget.showSubmitButton) {
        _returnResult(result);
      }
    } catch (e) {
      if (mounted && activeScanId == _scanEpoch) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  KtpReadabilityResult _validateKtpConstraints(KtpModel model) {
    return KtpExtractor.validateKtpReadability(
      model,
      options: widget.ktpOptions,
    );
  }

  Future<SmartDocumentResult> _processKtp(
    File imageFile, {
    File? originalImage,
    String source = 'camera',
  }) async {
    // 1. Unified card detection & perspective correction (returns null if already tight/unsure)
    final KtpCropResult cropResult =
        await KtpExtractor.detectAndCropKtp(imageFile);
    final File? croppedFile = cropResult.croppedFile;
    final File finalImage = croppedFile ?? imageFile;
    final File resolvedOriginal = originalImage ?? imageFile;

    // 2. Extract KTP Model with automatic zoomed-band & original-image fallback
    final ktpModel = await KtpExtractor.extractKtpWithZoomFallback(
      primaryImage: finalImage,
      secondaryImage:
          (croppedFile != null && imageFile.path != resolvedOriginal.path)
              ? imageFile
              : null,
      originalImage: resolvedOriginal,
      options: widget.ktpOptions,
    );
    final qualityMetrics = await KtpQualityDiagnostics.inspectFile(finalImage);
    final readability = _validateKtpConstraints(ktpModel);
    KtpQualityDiagnostics.logFrameTelemetry(
      source: source,
      imageMetrics: qualityMetrics,
      cropResult: cropResult,
      model: ktpModel,
      readability: readability,
      options: widget.ktpOptions,
    );
    final String? errorMessage = readability.errorMessage;

    // 3. Extract Pasfoto
    final File? photoFile = await KtpExtractor.cropKtpPhotoFile(finalImage);

    final bool isValid = errorMessage == null;

    return SmartDocumentResult(
      documentType: SmartDocumentType.ktp,
      imageFile: finalImage,
      isValid: isValid,
      rawText: ktpModel.rawText,
      ktpModel: ktpModel,
      ktpPhotoFile: photoFile,
      errorMessage: errorMessage,
    );
  }

  int _simValidationRank(SimValidationResult r) {
    if (r.isValid) return 1000;
    int score = 0;
    if (r.hasHeader) score += 100;
    if (r.hasGolongan) score += 80;
    if (r.isGolonganMatch == true) score += 70;
    if (r.isNameMatch == true) score += 60;
    if (r.nama != null) score += 30;
    if (r.hasNomorSim) score += 20;
    score += r.matchedKeywordsCount * 5;
    return score;
  }

  SimValidationResult _pickBetterSimValidation(
    SimValidationResult a,
    SimValidationResult b,
  ) {
    return _simValidationRank(b) > _simValidationRank(a) ? b : a;
  }

  Future<SmartDocumentResult> _processSim(File imageFile) async {
    final List<File> tempFilesToCleanup = [];
    // 1. Crop ID-1 standard card
    final File? croppedFile = await DocumentCropper.cropDocument(
      imageFile,
      SmartDocumentType.sim,
    );
    File finalImage = croppedFile ?? imageFile;

    // 2. OCR Text Recognition & SIM Validation (multi-pass for glossy/hologram SIMs)
    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFile(finalImage);
      final RecognizedText recognizedText =
          await textRecognizer.processImage(inputImage);
      String rawText = recognizedText.text;

      var validation = SimExtractorHelper.validateFromText(
        rawText,
        options: widget.simOptions,
        recognizedText: recognizedText,
      );

      // Pass 2: Fallback ke full image jika crop terlalu ketat
      if (!validation.isValid && croppedFile != null) {
        final origInput = InputImage.fromFile(imageFile);
        final origRecognized = await textRecognizer.processImage(origInput);
        final origValidation = SimExtractorHelper.validateFromText(
          origRecognized.text,
          options: widget.simOptions,
          recognizedText: origRecognized,
        );
        final picked = _pickBetterSimValidation(validation, origValidation);
        if (!identical(picked, validation)) {
          validation = picked;
          rawText = origRecognized.text;
        }
      }

      // Pass 3: Enhanced contrast grayscale OCR retry for hologram/glare SIM cards
      if (!validation.isValid) {
        final File? enhancedOcrFile =
            await DocumentCropper.createEnhancedOcrCopy(finalImage);
        if (enhancedOcrFile != null) {
          tempFilesToCleanup.add(enhancedOcrFile);
          final enhInput = InputImage.fromFile(enhancedOcrFile);
          final enhRecognized = await textRecognizer.processImage(enhInput);
          final enhValidation = SimExtractorHelper.validateFromText(
            enhRecognized.text,
            options: widget.simOptions,
            recognizedText: enhRecognized,
          );
          final picked = _pickBetterSimValidation(validation, enhValidation);
          if (!identical(picked, validation)) {
            validation = picked;
            rawText = enhRecognized.text;
          }
        }
      }

      // Pass 4: Orientation rescue (90 / 270 deg) for sideways gallery SIM photos
      if (!validation.isValid && !validation.hasHeader) {
        for (final angle in const [90, 270]) {
          final File? rotatedFile =
              await DocumentCropper.createRotatedCopy(imageFile, angle);
          if (rotatedFile == null) continue;
          tempFilesToCleanup.add(rotatedFile);

          final File? rotatedCrop = await DocumentCropper.cropDocument(
            rotatedFile,
            SmartDocumentType.sim,
          );
          final File candidateImage = rotatedCrop ?? rotatedFile;
          final rotRecognized = await textRecognizer
              .processImage(InputImage.fromFile(candidateImage));
          final rotValidation = SimExtractorHelper.validateFromText(
            rotRecognized.text,
            options: widget.simOptions,
            recognizedText: rotRecognized,
          );
          if (rotValidation.isValid) {
            validation = rotValidation;
            rawText = rotRecognized.text;
            finalImage = candidateImage;
            tempFilesToCleanup.remove(candidateImage);
            break;
          } else {
            final picked = _pickBetterSimValidation(validation, rotValidation);
            if (!identical(picked, validation)) {
              validation = picked;
              rawText = rotRecognized.text;
            }
          }
        }
      }

      final String? errorMsg = validation.isValid
          ? null
          : (validation.missingRequirements.isNotEmpty
              ? validation.missingRequirements.first
              : 'Foto bukan dokumen SIM. Pastikan kartu SIM asli berada di dalam bingkai.');

      return SmartDocumentResult(
        documentType: SmartDocumentType.sim,
        imageFile: finalImage,
        isValid: validation.isValid,
        rawText: rawText,
        simValidation: validation,
        errorMessage: errorMsg,
      );
    } finally {
      textRecognizer.close();
      for (final tmp in tempFilesToCleanup) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (_) {}
      }
    }
  }

  int _kkValidationRank(KartuKeluargaValidationResult r) {
    if (r.isValid) return 1000;
    int score = 0;
    if (r.hasHeader) score += 100;
    if (r.hasNomorKk) score += 100;
    if (r.hasNomorKk && !r.isNomorKkMatch) score += 80;
    if (r.isNikPresent) score += 60;
    if (r.isNamePresent) score += 40;
    score += r.matchedKeywordCount * 5;
    return score;
  }

  KartuKeluargaValidationResult _pickBetterKkValidation(
    KartuKeluargaValidationResult a,
    KartuKeluargaValidationResult b,
  ) {
    return _kkValidationRank(b) > _kkValidationRank(a) ? b : a;
  }

  Future<SmartDocumentResult> _processKartuKeluarga(File imageFile) async {
    final List<File> tempFilesToCleanup = [];
    // Crop & deskew Kartu Keluarga jika terdeteksi agar rapi dan teks terbaca jelas
    final File? croppedFile = await DocumentCropper.cropDocument(
      imageFile,
      SmartDocumentType.kartuKeluarga,
    );
    File finalImage = croppedFile ?? imageFile;

    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFile(finalImage);
      final RecognizedText recognizedText =
          await textRecognizer.processImage(inputImage);
      String rawText = recognizedText.text;

      var validation = KkExtractorHelper.validateFromText(
        rawText,
        options: widget.kkOptions,
        recognizedText: recognizedText,
      );

      // Pass 2: Dual-pass fallback ke original jika crop terlalu ketat
      if (!validation.isValid && croppedFile != null) {
        final origInput = InputImage.fromFile(imageFile);
        final origRecognized = await textRecognizer.processImage(origInput);
        final origValidation = KkExtractorHelper.validateFromText(
          origRecognized.text,
          options: widget.kkOptions,
          recognizedText: origRecognized,
        );
        final picked = _pickBetterKkValidation(validation, origValidation);
        if (!identical(picked, validation)) {
          validation = picked;
          rawText = origRecognized.text;
        }
      }

      // Pass 3: Enhanced grayscale/high-contrast OCR retry for faint/small KK table text
      if (!validation.isValid) {
        final File? enhancedOcrFile =
            await DocumentCropper.createEnhancedOcrCopy(finalImage);
        if (enhancedOcrFile != null) {
          tempFilesToCleanup.add(enhancedOcrFile);
          final enhInput = InputImage.fromFile(enhancedOcrFile);
          final enhRecognized = await textRecognizer.processImage(enhInput);
          final enhValidation = KkExtractorHelper.validateFromText(
            enhRecognized.text,
            options: widget.kkOptions,
            recognizedText: enhRecognized,
          );
          final picked = _pickBetterKkValidation(validation, enhValidation);
          if (!identical(picked, validation)) {
            validation = picked;
            rawText = enhRecognized.text;
          }
        }
      }

      // Pass 3b: Zoomed table-band OCR (Nama Lengkap + NIK column upscaled slices)
      // Specifically rescues tiny 5-9px NIK digits inside dense A4 KK tables.
      if (!validation.isValid &&
          validation.hasHeader &&
          validation.hasNomorKk &&
          validation.isNomorKkMatch) {
        final List<File> bandFiles =
            await DocumentCropper.createZoomedKkTableBands(finalImage);
        tempFilesToCleanup.addAll(bandFiles);
        final StringBuffer mergedTextBuf = StringBuffer(rawText);
        for (final bandFile in bandFiles) {
          final bandRecognized =
              await textRecognizer.processImage(InputImage.fromFile(bandFile));
          if (bandRecognized.text.trim().isNotEmpty) {
            mergedTextBuf.write('\n');
            mergedTextBuf.write(bandRecognized.text);
          }
          final bandValidation = KkExtractorHelper.validateFromText(
            mergedTextBuf.toString(),
            options: widget.kkOptions,
            recognizedText: recognizedText,
          );
          final picked = _pickBetterKkValidation(validation, bandValidation);
          if (!identical(picked, validation)) {
            validation = picked;
            rawText = mergedTextBuf.toString();
          }
          if (validation.isValid) break;
        }
      }

      // Pass 4: Orientation rescue (90 / 270 deg) for portrait or sideways KK gallery images
      if (!validation.isValid &&
          (!validation.hasHeader ||
              !validation.hasNomorKk ||
              !validation.isNikPresent)) {
        for (final angle in const [90, 270]) {
          final File? rotatedFile =
              await DocumentCropper.createRotatedCopy(imageFile, angle);
          if (rotatedFile == null) continue;
          tempFilesToCleanup.add(rotatedFile);

          final File? rotatedCrop = await DocumentCropper.cropDocument(
            rotatedFile,
            SmartDocumentType.kartuKeluarga,
          );
          final File candidateImage = rotatedCrop ?? rotatedFile;
          final rotInput = InputImage.fromFile(candidateImage);
          final rotRecognized = await textRecognizer.processImage(rotInput);
          var rotValidation = KkExtractorHelper.validateFromText(
            rotRecognized.text,
            options: widget.kkOptions,
            recognizedText: rotRecognized,
          );
          String rotRawText = rotRecognized.text;

          if (!rotValidation.isValid) {
            final File? rotEnhFile =
                await DocumentCropper.createEnhancedOcrCopy(candidateImage);
            if (rotEnhFile != null) {
              tempFilesToCleanup.add(rotEnhFile);
              final rotEnhRecognized = await textRecognizer
                  .processImage(InputImage.fromFile(rotEnhFile));
              final rotEnhValidation = KkExtractorHelper.validateFromText(
                rotEnhRecognized.text,
                options: widget.kkOptions,
                recognizedText: rotEnhRecognized,
              );
              final betterRot =
                  _pickBetterKkValidation(rotValidation, rotEnhValidation);
              if (!identical(betterRot, rotValidation)) {
                rotValidation = betterRot;
                rotRawText = rotEnhRecognized.text;
              }
            }
          }

          if (rotValidation.isValid) {
            validation = rotValidation;
            rawText = rotRawText;
            finalImage = candidateImage;
            tempFilesToCleanup.remove(candidateImage);
            break;
          } else {
            final picked = _pickBetterKkValidation(validation, rotValidation);
            if (!identical(picked, validation)) {
              validation = picked;
              rawText = rotRawText;
            }
          }
        }
      }

      final String? errorMsg = validation.isValid
          ? null
          : (validation.missingRequirements.isNotEmpty
              ? validation.missingRequirements.first
              : 'Foto bukan dokumen KK. Pastikan seluruh lembar KK asli berada di bingkai.');

      return SmartDocumentResult(
        documentType: SmartDocumentType.kartuKeluarga,
        imageFile: finalImage,
        isValid: validation.isValid,
        rawText: rawText,
        kkModel: validation.data,
        kkValidation: validation,
        errorMessage: errorMsg,
      );
    } finally {
      textRecognizer.close();
      for (final tmp in tempFilesToCleanup) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (_) {}
      }
    }
  }

  Future<SmartDocumentResult> _processSuratSehat(File imageFile) async {
    final List<File> tempFilesToCleanup = [];
    // 1. Crop & deskew Surat Sehat agar rapi, lurus, dan teks terbaca jelas
    final File? croppedFile = await DocumentCropper.cropDocument(
      imageFile,
      SmartDocumentType.suratSehat,
    );
    File finalImage = croppedFile ?? imageFile;

    final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFile(finalImage);
      final RecognizedText recognizedText =
          await textRecognizer.processImage(inputImage);
      String rawText = recognizedText.text;

      var validation = SuratSehatExtractorHelper.validateFromText(
        rawText,
        options: widget.suratSehatOptions,
        recognizedText: recognizedText,
      );

      // Pass 2: Fallback ke original image jika crop terlalu ketat
      if (!validation.isValid && croppedFile != null) {
        final origRecognized =
            await textRecognizer.processImage(InputImage.fromFile(imageFile));
        final origValidation = SuratSehatExtractorHelper.validateFromText(
          origRecognized.text,
          options: widget.suratSehatOptions,
          recognizedText: origRecognized,
        );
        if (origValidation.isValid ||
            (origRecognized.text.trim().length > rawText.trim().length &&
                !validation.hasHeader)) {
          validation = origValidation;
          rawText = origRecognized.text;
        }
      }

      // Pass 3: Enhanced contrast OCR retry jika teks redup/tipis
      if (!validation.isValid) {
        final File? enhFile =
            await DocumentCropper.createEnhancedOcrCopy(finalImage);
        if (enhFile != null) {
          tempFilesToCleanup.add(enhFile);
          final enhRecognized =
              await textRecognizer.processImage(InputImage.fromFile(enhFile));
          final enhValidation = SuratSehatExtractorHelper.validateFromText(
            enhRecognized.text,
            options: widget.suratSehatOptions,
            recognizedText: enhRecognized,
          );
          if (enhValidation.isValid) {
            validation = enhValidation;
            rawText = enhRecognized.text;
          }
        }
      }

      // Pass 4: Auto-rotation 90/270 deg jika foto miring dari galeri
      if (!validation.isValid) {
        for (final angle in const [90, 270]) {
          final File? rotatedFile =
              await DocumentCropper.createRotatedCopy(imageFile, angle);
          if (rotatedFile == null) continue;
          tempFilesToCleanup.add(rotatedFile);

          final File? rotatedCrop = await DocumentCropper.cropDocument(
            rotatedFile,
            SmartDocumentType.suratSehat,
          );
          final File candidateImage = rotatedCrop ?? rotatedFile;
          final rotRecognized = await textRecognizer
              .processImage(InputImage.fromFile(candidateImage));
          final rotValidation = SuratSehatExtractorHelper.validateFromText(
            rotRecognized.text,
            options: widget.suratSehatOptions,
            recognizedText: rotRecognized,
          );
          if (rotValidation.isValid) {
            validation = rotValidation;
            rawText = rotRecognized.text;
            finalImage = candidateImage;
            tempFilesToCleanup.remove(candidateImage);
            break;
          }
        }
      }

      final String? errorMsg = validation.isValid
          ? null
          : (validation.missingRequirements.isNotEmpty
              ? validation.missingRequirements.first
              : 'Dokumen tidak mengandung keterangan "Sehat" atau "Surat Sehat".');

      return SmartDocumentResult(
        documentType: SmartDocumentType.suratSehat,
        imageFile: finalImage,
        isValid: validation.isValid,
        rawText: rawText,
        suratSehatModel: validation.data,
        suratSehatValidation: validation,
        errorMessage: errorMsg,
      );
    } finally {
      textRecognizer.close();
      for (final tmp in tempFilesToCleanup) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (_) {}
      }
    }
  }

  void _returnResult(SmartDocumentResult result) {
    if (widget.onSubmit != null) {
      widget.onSubmit!(result);
    } else {
      Navigator.of(context).pop(result);
    }
  }

  void _retakePhoto() {
    setState(() {
      _capturedImageFile = null;
      _latestResult = null;
    });
    _startKtpImageStreamIfNeeded();
  }

  // ---------------------------------------------------------------------------
  // Build UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9F9FF),
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top Header Bar: Back Chevron + Title
                _buildTopBar(),

                // 2. Stepper Header ("TAHAPAN BERKAS", 3 Bars, 3 Steps)
                if (widget.showStepper)
                  SmartDocumentStepperHeader(
                    activeType: widget.documentType,
                    currentStep: widget.currentStep,
                    completedSteps: widget.completedSteps,
                    onStepTapped: widget.onStepTapped,
                    includeSimStep: widget.includeSimStep,
                  ),

                // Scrollable middle section: Viewfinder & Panduan
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: EdgeInsets.symmetric(vertical: 4.h),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 4.h),
                        // 3. Viewfinder Container (Camera Preview + Watermark Overlay)
                        _buildViewfinder(),

                        SizedBox(height: 10.h),

                        // 4. Panduan Pemindaian Card (dengan "Lanjutkan membaca...")
                        _buildGuidanceCard(),

                        SizedBox(height: 8.h),
                      ],
                    ),
                  ),
                ),

                // 5. Fixed Bottom Section: Shutter Row & Optional Submit Button
                Container(
                  padding: EdgeInsets.only(top: 6.h, bottom: 10.h),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9F9FF),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF002245).withOpacity(0.04),
                        blurRadius: 10.r,
                        offset: Offset(0, -3.h),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildShutterRow(),
                      if (widget.showSubmitButton &&
                          _capturedImageFile != null &&
                          _latestResult != null &&
                          !_latestResult!.isValid &&
                          (_latestResult!.errorMessage ?? '').isNotEmpty) ...[
                        SizedBox(height: 8.h),
                        _buildValidationErrorBanner(
                            _latestResult!.errorMessage!),
                      ],
                      // Tombol kirim hanya muncul jika dokumen sudah diambil/dipilih
                      if (widget.showSubmitButton &&
                          _capturedImageFile != null) ...[
                        SizedBox(height: 10.h),
                        _buildSubmitButton(),
                      ],
                      // Tombol Lewati (opsional, misal untuk SIM jika user tidak memiliki SIM)
                      if (widget.showSkipButton) ...[
                        SizedBox(height: 8.h),
                        _buildSkipButton(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 7. Processing Overlay Spinner (Simpel: Circle loading dibungkus container)
          if (_isProcessing)
            Container(
              color: Colors.black.withOpacity(0.35),
              child: Center(
                child: Container(
                  width: 68.r,
                  height: 68.r,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16.r),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.12),
                        blurRadius: 16.r,
                        offset: Offset(0, 4.h),
                      ),
                    ],
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 32.r,
                      height: 32.r,
                      child: CircularProgressIndicator(
                        valueColor:
                            AlwaysStoppedAnimation<Color>(widget.accentColor),
                        strokeWidth: 3.2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
      child: Row(
        children: [
          if (widget.showBackButton) ...[
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: const Color(0xFF111C2D),
                size: 20.sp,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            SizedBox(width: 12.w),
          ],
          Expanded(
            child: Text(
              widget.headerTitle ?? widget.documentType.defaultTitle,
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                color: const Color(0xFF0B3866),
                fontSize: 16.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewfinder() {
    final bool isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    // Determine card dimensions based on document aspect ratio
    final double cardWidth = isLandscape
        ? (widget.documentType == SmartDocumentType.suratSehat ? 260.0 : 320.0)
        : 350.w;
    final double cardHeight = widget.documentType ==
            SmartDocumentType.suratSehat
        ? (cardWidth / 1.15)
            .clamp(260.0, 300.0)
            .h // Portrait A4 box dibuat proporsional agar seluruh halaman pas tanpa scroll
        : (cardWidth / widget.documentType.aspectRatio);

    final Size? rawPreviewSize = _controller?.value.previewSize;
    final Size previewBoxSize = rawPreviewSize == null
        ? Size(cardWidth, cardHeight)
        : (isLandscape
            ? rawPreviewSize
            : Size(rawPreviewSize.height, rawPreviewSize.width));
    _latestViewfinderSize = Size(cardWidth, cardHeight);
    _latestPreviewBoxSize = previewBoxSize;

    final bool isCameraActive =
        _controller != null && _controller!.value.isInitialized && !_isDisposed;

    return Center(
      child: Container(
        width: cardWidth,
        decoration: BoxDecoration(
          color: const Color(0xFF111C2D),
          borderRadius: BorderRadius.circular(20.r),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF002245).withOpacity(0.16),
              blurRadius: 18.r,
              offset: Offset(0, 8.h),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20.r),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Main Camera / Image Frame
              SizedBox(
                width: cardWidth,
                height: cardHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 1. Live Camera or Frozen Picture
                    if (_capturedImageFile != null)
                      Image.file(
                        _capturedImageFile!,
                        fit: BoxFit.contain,
                      )
                    else if (isCameraActive)
                      GestureDetector(
                        onTapDown: (TapDownDetails details) async {
                          final controller = _controller;
                          if (controller == null ||
                              !controller.value.isInitialized) {
                            return;
                          }
                          try {
                            final offset = Offset(
                              (details.localPosition.dx / cardWidth)
                                  .clamp(0.0, 1.0),
                              (details.localPosition.dy / cardHeight)
                                  .clamp(0.0, 1.0),
                            );
                            await controller.setFocusPoint(offset);
                            await controller.setFocusMode(FocusMode.auto);
                          } catch (_) {}
                        },
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: previewBoxSize.width,
                            height: previewBoxSize.height,
                            child: CameraPreview(_controller!),
                          ),
                        ),
                      )
                    else if (_cameraPermissionDenied)
                      Container(
                        color: const Color(0xFF111C2D),
                        padding: EdgeInsets.symmetric(horizontal: 20.w),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.no_photography_outlined,
                                color: const Color(0xFFFD990F),
                                size: 38.r,
                              ),
                              SizedBox(height: 10.h),
                              Text(
                                'Izin Kamera Belum Diberikan',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: Colors.white,
                                  fontSize: 13.sp,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 6.h),
                              Text(
                                'Aplikasi memerlukan izin akses kamera untuk memindai dokumen fisik.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: Colors.white.withOpacity(0.75),
                                  fontSize: 11.sp,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(height: 12.h),
                              ElevatedButton(
                                onPressed: _requestCameraPermissionAndInit,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFD990F),
                                  foregroundColor: Colors.white,
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 16.w, vertical: 8.h),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10.r),
                                  ),
                                ),
                                child: Text(
                                  'Izinkan Kamera',
                                  style: TextStyle(
                                    fontFamily: 'Plus Jakarta Sans',
                                    fontSize: 11.5.sp,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (_cameraInitFailed)
                      Container(
                        color: const Color(0xFF111C2D),
                        padding: EdgeInsets.symmetric(horizontal: 20.w),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.videocam_off_outlined,
                                color: const Color(0xFFFD990F),
                                size: 38.r,
                              ),
                              SizedBox(height: 10.h),
                              Text(
                                'Kamera Gagal Dimuat',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: Colors.white,
                                  fontSize: 13.sp,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 6.h),
                              Text(
                                'Sensor kamera sedang sibuk atau tidak merespons.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: Colors.white.withOpacity(0.75),
                                  fontSize: 11.sp,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(height: 12.h),
                              ElevatedButton(
                                onPressed: () {
                                  if (_cameraPermissionPermanentlyDenied) {
                                    openAppSettings();
                                  } else {
                                    _initCamera(manualRetry: true);
                                  }
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFD990F),
                                  foregroundColor: Colors.white,
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 14.w, vertical: 8.h),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10.r),
                                  ),
                                ),
                                child: Text(
                                  _cameraPermissionPermanentlyDenied
                                      ? 'Buka Pengaturan'
                                      : 'Coba Lagi',
                                  style: TextStyle(
                                    fontFamily: 'Plus Jakarta Sans',
                                    fontSize: 11.5.sp,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Container(
                        color: const Color(0xFF111C2D),
                        child: Center(
                          child: CircularProgressIndicator(
                            valueColor: AlwaysStoppedAnimation<Color>(
                                widget.accentColor),
                            strokeWidth: 2.5,
                          ),
                        ),
                      ),

                    // 2. Custom Watermark & Corners Painter
                    if (_capturedImageFile == null &&
                        !_cameraPermissionDenied &&
                        !_cameraInitFailed)
                      IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _isLiveKtpTrackingEnabled
                              ? Listenable.merge([
                                  _laserAnimation,
                                  _liveTracker.listenable,
                                ])
                              : _laserAnimation,
                          builder: (context, child) {
                            final snap = _liveTracker.snapshot;
                            final bool trackActive =
                                _isLiveKtpTrackingEnabled && isCameraActive;
                            final CardCorners? trackedCorners = trackActive
                                ? _liveTracker.interpolatedCorners()
                                : null;
                            final KtpTrackingStatus activeStatus = trackActive
                                ? snap.status
                                : KtpTrackingStatus.searching;
                            return CustomPaint(
                              size: Size(cardWidth, cardHeight),
                              painter: SmartDocumentWatermarkPainter(
                                documentType: widget.documentType,
                                laserProgress: _laserAnimation.value,
                                showWatermark: !isCameraActive,
                                showLaser: isCameraActive &&
                                    activeStatus != KtpTrackingStatus.locked,
                                cornerRadius: 20.r,
                                trackedCorners: trackedCorners,
                                trackingStatus: activeStatus,
                              ),
                            );
                          },
                        ),
                      ),

                    // 2b. Stabilized KTP tracking indicator pill
                    if (_isLiveKtpTrackingEnabled &&
                        _capturedImageFile == null &&
                        !_cameraPermissionDenied &&
                        !_cameraInitFailed)
                      Positioned(
                        top: 10.h,
                        left: 10.w,
                        child: IgnorePointer(
                          child: ValueListenableBuilder<KtpTrackingSnapshot>(
                            valueListenable: _liveTracker.listenable,
                            builder: (context, snap, _) {
                              return KtpTrackingStatusBadge(
                                status: snap.status,
                              );
                            },
                          ),
                        ),
                      ),

                    // 3. Top-Right Quick Camera Actions (Flash & Lens Switch)
                    if (isCameraActive && _capturedImageFile == null)
                      Positioned(
                        top: 10.h,
                        right: 10.w,
                        child: Row(
                          children: [
                            _buildCameraActionIcon(
                              icon: _flashMode == FlashMode.torch
                                  ? Icons.flash_on_rounded
                                  : Icons.flash_off_rounded,
                              onTap: _toggleFlash,
                            ),
                            SizedBox(width: 8.w),
                            _buildCameraActionIcon(
                              icon: Icons.flip_camera_ios_rounded,
                              onTap: _switchCamera,
                            ),
                          ],
                        ),
                      ),

                    // 4. Retake Button when image is captured
                    if (_capturedImageFile != null)
                      Positioned(
                        top: 10.h,
                        right: 10.w,
                        child: _buildCameraActionIcon(
                          icon: Icons.refresh_rounded,
                          onTap: _retakePhoto,
                          label: 'Ulangi',
                        ),
                      ),
                  ],
                ),
              ),

              // Bottom Viewfinder Subtitle Banner
              Container(
                width: cardWidth,
                padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
                color: const Color(0xFF0F1722),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.crop_free_rounded,
                      color: const Color(0xFFFD990F),
                      size: 16.sp,
                    ),
                    SizedBox(width: 6.w),
                    Flexible(
                      child: Text(
                        widget.documentType.viewfinderHint,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          color: Colors.white,
                          fontSize: 11.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraActionIcon({
    required IconData icon,
    required VoidCallback onTap,
    String? label,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(8.r),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.50),
          borderRadius: BorderRadius.circular(20.r),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 17.sp),
            if (label != null) ...[
              SizedBox(width: 4.w),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  color: Colors.white,
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGuidanceCard() {
    final title = widget.guidanceTitle ?? widget.documentType.guidanceTitle;
    final tips = widget.guidanceTips ?? widget.documentType.guidanceTips;
    final bool hasManyTips = tips.length > 2;
    final displayedTips =
        (!_isGuidanceExpanded && hasManyTips) ? tips.take(2).toList() : tips;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 12.h),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18.r),
          border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Card Title Header
            Row(
              children: [
                SvgPicture.asset(
                  'assets/icons/ic_lamp.svg',
                  package: 'smart_id_extractor',
                  width: 17.r,
                  height: 17.r,
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      color: const Color(0xFF002245),
                      fontSize: 13.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8.h),

            // Tip Bullet Points
            for (final tip in displayedTips)
              Padding(
                padding: EdgeInsets.only(bottom: 6.h),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 5.r,
                      height: 5.r,
                      margin: EdgeInsets.only(top: 5.h, right: 8.w),
                      decoration: const BoxDecoration(
                        color: Color(0xFFFD990F),
                        shape: BoxShape.circle,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        tip,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          color: const Color(0xFF43474F),
                          fontSize: 11.sp,
                          height: 1.3,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // "Lanjutkan membaca" / "Ciutkan" text toggle
            if (hasManyTips)
              GestureDetector(
                onTap: () {
                  setState(() {
                    _isGuidanceExpanded = !_isGuidanceExpanded;
                  });
                },
                child: Padding(
                  padding: EdgeInsets.only(top: 2.h),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _isGuidanceExpanded
                            ? 'Sembunyikan panduan'
                            : 'Lanjutkan membaca...',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          color: const Color(0xFFFD990F),
                          fontSize: 11.5.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 4.w),
                      Icon(
                        _isGuidanceExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: const Color(0xFFFD990F),
                        size: 16.sp,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildShutterRow() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 24.w),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Gallery Button on the Left
          if (widget.enableGallery)
            GestureDetector(
              onTap: _pickFromGallery,
              child: SizedBox(
                width: 60.w,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 46.r,
                      height: 46.r,
                      decoration: BoxDecoration(
                        color: const Color(0xFF002245).withOpacity(0.06),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: SvgPicture.asset(
                        'assets/icons/ic_galeri.svg',
                        package: 'smart_id_extractor',
                        width: 22.r,
                        height: 22.r,
                        colorFilter: const ColorFilter.mode(
                          Color(0xFF002245),
                          BlendMode.srcIn,
                        ),
                      ),
                    ),
                    SizedBox(height: 5.h),
                    Text(
                      'Galeri',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        color: const Color(0xFF002245),
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SizedBox(width: 60.w),

          // Center: Circular Orange Shutter Button & Label (Changes to "Ulangi" when photo is filled)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: _capturedImageFile != null
                    ? _retakePhoto
                    : _captureFromCamera,
                child: Container(
                  width: 74.r,
                  height: 74.r,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFFD990F).withOpacity(0.18),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFD990F).withOpacity(0.24),
                        blurRadius: 16.r,
                        spreadRadius: 2.r,
                        offset: Offset(0, 3.h),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 58.r,
                    height: 58.r,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFFFD990F),
                    ),
                    alignment: Alignment.center,
                    child: _capturedImageFile != null
                        ? Icon(
                            Icons.refresh_rounded,
                            size: 30.r,
                            color: Colors.white,
                          )
                        : SvgPicture.asset(
                            'assets/icons/ic_camera.svg',
                            package: 'smart_id_extractor',
                            width: 26.r,
                            height: 26.r,
                            colorFilter: const ColorFilter.mode(
                              Colors.white,
                              BlendMode.srcIn,
                            ),
                          ),
                  ),
                ),
              ),
              SizedBox(height: 6.h),
              Text(
                _capturedImageFile != null
                    ? 'Ulangi'
                    : widget.documentType.shutterLabel,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  color: const Color(0xFF0B3866),
                  fontSize: 12.5.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),

          // Right Spacer to balance Gallery button width
          SizedBox(width: 60.w),
        ],
      ),
    );
  }

  Widget _buildValidationErrorBanner(String message) {
    final bool showRepeatedHelp = _consecutiveValidationFailures >= 3;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(10.r),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: const Color(0xFFDC2626),
                  size: 16.sp,
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: Text(
                    message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 11.5.sp,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF991B1B),
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
            if (showRepeatedHelp) ...[
              SizedBox(height: 6.h),
              Text(
                'Tips: Gunakan pencahayaan terang tanpa pantulan flash atau pilih foto yang lebih jelas dari Galeri.',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 10.5.sp,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF7F1D1D),
                  height: 1.3,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSubmitButton() {
    final String label =
        widget.submitButtonLabel ?? widget.documentType.submitButtonLabel;
    final bool canSubmit = _latestResult != null && _latestResult!.isValid;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      child: SizedBox(
        height: 50.h,
        child: ElevatedButton(
          onPressed: canSubmit ? () => _returnResult(_latestResult!) : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0B3866),
            disabledBackgroundColor: const Color(0xFF0B3866).withOpacity(0.40),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14.r),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.documentType == SmartDocumentType.suratSehat) ...[
                Icon(Icons.check_circle_outline_rounded,
                    color: Colors.white, size: 18.sp),
                SizedBox(width: 8.w),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  color: Colors.white,
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSkipButton() {
    final String label =
        widget.skipButtonLabel ?? 'Lewati / Tidak Punya Dokumen';

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      child: SizedBox(
        height: 44.h,
        child: TextButton(
          onPressed: widget.onSkip,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF64748B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12.r),
              side: const BorderSide(color: Color(0xFFCBD5E1), width: 1.0),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  color: const Color(0xFF64748B),
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(width: 6.w),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13.sp,
                color: const Color(0xFF64748B),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
