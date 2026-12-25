import 'custom_snackbar.dart';
// ignore_for_file: deprecated_member_use

import 'dart:io';
import 'dart:math';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../ktp_extractor.dart';
import '../utils/camera_lifecycle_coordinator.dart';
import '../utils/ktp_live_tracker.dart';
import '../utils/ktp_quality_diagnostics.dart';
import '../utils/utils.dart';

/// A full-screen live camera view with smart KTP card frame overlay,
/// real-time flexible quadrilateral tracking (Normal, Tilt, 3D Perspective Trapezoid, and Free Rotation),
/// and auto-capture with autofocus settling and stabilization time.
class KtpCameraScreen extends StatefulWidget {
  /// Whether auto-capture is enabled by default. Defaults to true.
  final bool autoCapture;

  /// Duration in milliseconds for the camera to settle autofocus before auto-capturing.
  /// Defaults to 1300 ms.
  final int focusHoldDurationMs;

  /// Custom prompt text displayed above or below the viewfinder.
  final String? title;

  /// Subtitle or instruction line below title.
  final String? subtitle;

  /// Header title for the screen. Defaults to 'KTP - OCR SCANNER'.
  final String headerTitle;

  /// Whether to show the gallery picker button allowing the user to select an image from the gallery.
  /// If true, the gallery button is visible.
  /// If false, the gallery button is hidden.
  /// Defaults to true.
  final bool enableGallery;

  /// Custom color for the loading indicator spinners, progress ring, and active status accents.
  /// Defaults to amber/orange accent (const Color(0xFFF59E0B)).
  final Color loadingColor;

  /// Optional callback when user taps "Isi Manual".
  final VoidCallback? onManualInput;

  /// Optional callback invoked when OCR succeeds instead of popping the route.
  final ValueChanged<KtpCameraResult>? onSuccess;

  const KtpCameraScreen({
    super.key,
    this.autoCapture = true,
    this.focusHoldDurationMs = 1300,
    this.title,
    this.subtitle,
    this.headerTitle = 'KTP - OCR SCANNER',
    this.enableGallery = true,
    this.loadingColor = const Color(0xFFF59E0B),
    this.onManualInput,
    this.onSuccess,
  });

  @override
  State<KtpCameraScreen> createState() => _KtpCameraScreenState();
}

class _KtpCameraScreenState extends State<KtpCameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _cameraIndex = -1;

  bool _isCapturing = false;
  bool _isDisposed = false;
  int _scanEpoch = 0;
  bool _cameraPermissionDenied = false;
  bool _cameraPermissionPermanentlyDenied = false;
  File? _capturedFreezeFile;

  late AnimationController _laserAnimationController;
  late Animation<double> _laserAnimation;
  final KtpLiveTracker _liveTracker = KtpLiveTracker();
  Size _latestViewfinderSize = const Size(358, 226);
  Size _latestPreviewBoxSize = const Size(720, 1280);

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

  bool _isInitializingCamera = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _liveTracker.reset();
      final CameraController? cameraController = _controller;
      _controller = null;
      if (mounted) {
        setState(() {});
      }
      CameraLifecycleCoordinator.release(cameraController);
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null || !_controller!.value.isInitialized) {
        _initCamera();
      }
    }
  }

  Future<void> _requestCameraPermissionAndInit() async {
    final currentStatus = await Permission.camera.status;

    if (currentStatus.isPermanentlyDenied) {
      final opened = await openAppSettings();
      if (!opened) {
        await Permission.camera.request();
      }
      return;
    }

    final status = await Permission.camera.request();
    if (status.isGranted) {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = false;
          _cameraPermissionPermanentlyDenied = false;
        });
      }
      _initCamera();
    } else if (status.isPermanentlyDenied) {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = true;
          _cameraPermissionPermanentlyDenied = true;
        });
      }
      await openAppSettings();
    } else {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = true;
          _cameraPermissionPermanentlyDenied = false;
        });
      }
    }
  }

  Future<void> _initCamera() async {
    if (_isDisposed || _isInitializingCamera) return;
    _isInitializingCamera = true;
    try {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (mounted) {
          setState(() {
            _cameraPermissionDenied = true;
            _cameraPermissionPermanentlyDenied = status.isPermanentlyDenied;
          });
        }
        return;
      }

      if (mounted && _cameraPermissionDenied) {
        setState(() {
          _cameraPermissionDenied = false;
          _cameraPermissionPermanentlyDenied = false;
        });
      }

      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        return;
      }

      for (var i = 0; i < _cameras.length; i++) {
        if (_cameras[i].lensDirection == CameraLensDirection.back) {
          _cameraIndex = i;
          break;
        }
      }

      if (_cameraIndex == -1) _cameraIndex = 0;

      await _startLiveCamera(_cameras[_cameraIndex]);
    } catch (e) {
      // Ignored
    } finally {
      _isInitializingCamera = false;
    }
  }

  Future<void> _startLiveCamera(CameraDescription camera) async {
    if (_isDisposed) return;

    final oldController = _controller;
    _controller = null;
    if (mounted) {
      setState(() {});
    }
    await CameraLifecycleCoordinator.release(oldController);

    try {
      final controller = await CameraLifecycleCoordinator.openWithFallback(
        description: camera,
        presets: const [
          ResolutionPreset.veryHigh,
          ResolutionPreset.high,
          ResolutionPreset.medium,
        ],
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
        isAborted: () => !mounted || _isDisposed,
      );

      _controller = controller;

      // Lock portrait orientation for consistent OCR
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);

      // Attempt auto-focus & exposure lock if supported
      try {
        await controller.setFocusMode(FocusMode.auto);
        await controller.setFocusPoint(const Offset(0.5, 0.42));
      } catch (_) {}
      try {
        await controller.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      // Always start image stream for real-time card guide & detection
      _startImageStream();

      setState(() {});
    } catch (e) {
      // Ignored
    }
  }

  Future<KtpModel> _extractWithFallback({
    required File primaryImage,
    File? secondaryImage,
    required File originalImage,
  }) {
    return KtpExtractor.extractKtpWithZoomFallback(
      primaryImage: primaryImage,
      secondaryImage: secondaryImage,
      originalImage: originalImage,
    );
  }

  void _startImageStream() {
    final controller = _controller;
    if (_isDisposed ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isStreamingImages ||
        _cameraIndex < 0 ||
        _cameraIndex >= _cameras.length) {
      return;
    }

    final CameraDescription activeCamera = _cameras[_cameraIndex];
    try {
      controller.startImageStream((CameraImage image) {
        if (_isDisposed ||
            !mounted ||
            _isCapturing ||
            _capturedFreezeFile != null ||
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

  Future<void> _processAndValidateKtpFile({
    required String source,
    required File candidateImage,
    required File originalFile,
    required int scanId,
  }) async {
    final KtpCropResult cropResult =
        await KtpExtractor.detectAndCropKtp(candidateImage);
    final File? rectifiedCrop = cropResult.croppedFile;
    final File finalImage = rectifiedCrop ?? candidateImage;

    final KtpModel model = await _extractWithFallback(
      primaryImage: finalImage,
      secondaryImage: (rectifiedCrop != null &&
              candidateImage.path != originalFile.path &&
              candidateImage.path != finalImage.path)
          ? candidateImage
          : null,
      originalImage: originalFile,
    );

    final KtpImageQualityMetrics qualityMetrics =
        await KtpQualityDiagnostics.inspectFile(finalImage);
    final validation = KtpExtractor.validateKtpReadability(model);
    KtpQualityDiagnostics.logFrameTelemetry(
      source: source,
      imageMetrics: qualityMetrics,
      cropResult: cropResult,
      model: model,
      readability: validation,
    );

    if (!mounted || _isDisposed || scanId != _scanEpoch) {
      return;
    }

    final File? photoFile = await KtpExtractor.cropKtpPhotoFile(finalImage);
    if (!mounted || _isDisposed || scanId != _scanEpoch) {
      return;
    }

    if (!validation.isValid) {
      setState(() {
        _isCapturing = false;
        _capturedFreezeFile = null;
      });
      showCustomSnackBar(
        context,
        validation.errorMessage ??
            'Foto KTP Anda kurang jelas sehingga teks tidak terbaca utuh. Ulangi dengan cahaya terang & fokus.',
      );
      if (_controller != null &&
          _controller!.value.isInitialized &&
          !_controller!.value.isStreamingImages) {
        _startImageStream();
      }
      return;
    }

    // Ensure no stale error snackbar from an earlier failed frame stays visible.
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final result = KtpCameraResult(
      model: model,
      imageFile: finalImage,
      photoFile: photoFile,
    );
    if (widget.onSuccess != null) {
      widget.onSuccess!(result);
    } else {
      Navigator.of(context).pop(result);
    }
  }

  Future<void> _triggerCapture({bool isAuto = false}) async {
    final controller = _controller;
    if (_isCapturing ||
        controller == null ||
        !controller.value.isInitialized ||
        _isDisposed) {
      return;
    }

    final int scanId = ++_scanEpoch;
    _isCapturing = true;
    _liveTracker.reset();
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();

    if (mounted) {
      setState(() {});
    }

    try {
      if (controller.value.isStreamingImages) {
        try {
          await controller.stopImageStream();
        } catch (_) {}
      }

      if (_controller == null ||
          !_controller!.value.isInitialized ||
          _isDisposed ||
          scanId != _scanEpoch) {
        if (mounted && scanId == _scanEpoch) {
          setState(() {
            _isCapturing = false;
          });
        }
        return;
      }

      // Re-trigger focus cleanly before taking picture so close-up KTP text is crisp
      try {
        await controller.setFocusMode(FocusMode.auto);
        await controller.setFocusPoint(const Offset(0.5, 0.5));
      } catch (_) {}

      final XFile picture = await controller.takePicture();
      HapticFeedback.heavyImpact();
      final File originalFile = File(picture.path);

      // Immediately freeze the captured frame so moving the camera doesn't change what's on screen
      if (mounted && !_isDisposed && scanId == _scanEpoch) {
        setState(() {
          _capturedFreezeFile = originalFile;
        });
      }

      // Use a generous 10% viewport bleed so preview/capture aspect ratios or slight tilt
      // never clip card edges, then run the exact same unified card crop/deskew pipeline as Gallery.
      final double cardWidth = 358.w;
      final double cardHeight = cardWidth / 1.5858;
      final File? frameCrop = await cropCameraViewport(
        imageFile: originalFile,
        screenSize: Size(cardWidth, cardHeight),
        viewportRect: Rect.fromLTWH(0, 0, cardWidth, cardHeight),
        bleedFraction: 0.10,
      );

      await _processAndValidateKtpFile(
        source: 'camera',
        candidateImage: frameCrop ?? originalFile,
        originalFile: originalFile,
        scanId: scanId,
      );
    } catch (e) {
      if (mounted && !_isDisposed && scanId == _scanEpoch) {
        setState(() {
          _isCapturing = false;
          _capturedFreezeFile = null;
        });
        showCustomSnackBar(
          context,
          'Terjadi kesalahan saat memproses gambar e-KTP. Silakan coba lagi.',
        );
        if (_controller != null &&
            _controller!.value.isInitialized &&
            !_controller!.value.isStreamingImages) {
          _startImageStream();
        }
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (_isCapturing || _isDisposed) return;

    // Clear any stale validation snackbar from a previous capture before picking.
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();

    // Temporarily pause streaming if active so camera doesn't run in background
    _liveTracker.reset();
    if (_controller != null && _controller!.value.isInitialized) {
      try {
        if (_controller!.value.isStreamingImages) {
          await _controller!.stopImageStream();
        }
      } catch (_) {}
    }

    int? scanId;
    try {
      final picker = ImagePicker();
      final XFile? pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
      );

      if (pickedFile == null || !mounted || _isDisposed) {
        if (mounted && !_isDisposed) {
          setState(() {
            _isCapturing = false;
          });
        }
        // If camera was disposed while gallery was open, reinitialize it
        if (_controller == null || !_controller!.value.isInitialized) {
          _initCamera();
        } else if (!_controller!.value.isStreamingImages) {
          _startImageStream();
        }
        return;
      }

      scanId = ++_scanEpoch;
      _isCapturing = true;
      HapticFeedback.mediumImpact();

      if (mounted) {
        setState(() {});
      }

      final File originalFile = File(pickedFile.path);
      await _processAndValidateKtpFile(
        source: 'gallery',
        candidateImage: originalFile,
        originalFile: originalFile,
        scanId: scanId,
      );
    } catch (e) {
      if (mounted && !_isDisposed && (scanId == null || scanId == _scanEpoch)) {
        setState(() {
          _isCapturing = false;
          _capturedFreezeFile = null;
        });
        showCustomSnackBar(
          context,
          'Terjadi kesalahan saat memproses gambar e-KTP. Silakan coba lagi.',
        );
        if (_controller != null &&
            _controller!.value.isInitialized &&
            !_controller!.value.isStreamingImages) {
          _startImageStream();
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
    final controller = _controller;
    _controller = null;
    CameraLifecycleCoordinator.release(controller);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final double cardWidth = isLandscape ? 320.0 : 358.w;
    final double cardHeight = cardWidth / 1.5858;
    final Size? rawPreviewSize = _controller?.value.previewSize;
    final Size previewBoxSize = rawPreviewSize == null
        ? Size(cardWidth, cardHeight)
        : (isLandscape
            ? rawPreviewSize
            : Size(rawPreviewSize.height, rawPreviewSize.width));
    _latestViewfinderSize = Size(cardWidth, cardHeight);
    _latestPreviewBoxSize = previewBoxSize;

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9FF),
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top Header Bar: Chevron Back + Title
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16.w,
                    vertical: 10.h,
                  ),
                  child: Row(
                    children: [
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
                      Expanded(
                        child: Text(
                          widget.headerTitle,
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
                ),

                // Middle scrollable section: Title, Viewfinder & Panduan
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: EdgeInsets.symmetric(vertical: 4.h),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 2. Title & Instruction Subtitle
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20.w),
                          child: Column(
                            children: [
                              Text(
                                widget.title != null &&
                                        widget.title != 'Auto-Capture' &&
                                        widget.title != 'Manual Shutter'
                                    ? widget.title!
                                    : 'Posisikan e-KTP di Dalam Bingkai',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: const Color(0xFF0F172A),
                                  fontSize: 15.sp,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              SizedBox(height: 6.h),
                              Text(
                                widget.subtitle ??
                                    'Sejajarkan 4 sudut kartu dan pastikan NIK terlihat jelas',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  color: const Color(0xFF64748B),
                                  fontSize: 11.sp,
                                  fontWeight: FontWeight.w400,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),

                        SizedBox(height: 14.h),

                        // 3. Static/Fixed KTP Card Viewfinder Frame
                        Center(
                          child: Container(
                            width: cardWidth,
                            height: cardHeight,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20.r),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      const Color(0xFF002245).withOpacity(0.12),
                                  blurRadius: 20.r,
                                  offset: Offset(0, 8.h),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(20.r),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // 3a. Camera Preview / Frozen Captured Picture
                                  _capturedFreezeFile != null
                                      ? Image.file(
                                          _capturedFreezeFile!,
                                          fit: BoxFit.cover,
                                        )
                                      : _controller != null &&
                                              _controller!
                                                  .value.isInitialized &&
                                              !_isDisposed
                                          ? GestureDetector(
                                              onTapDown: (TapDownDetails
                                                  details) async {
                                                final controller = _controller;
                                                if (controller == null ||
                                                    !controller
                                                        .value.isInitialized) {
                                                  return;
                                                }
                                                try {
                                                  final offset = Offset(
                                                    (details.localPosition.dx /
                                                            cardWidth)
                                                        .clamp(0.0, 1.0),
                                                    (details.localPosition.dy /
                                                            cardHeight)
                                                        .clamp(0.0, 1.0),
                                                  );
                                                  await controller
                                                      .setFocusPoint(offset);
                                                  await controller.setFocusMode(
                                                      FocusMode.auto);
                                                } catch (_) {}
                                              },
                                              child: FittedBox(
                                                fit: BoxFit.cover,
                                                child: SizedBox(
                                                  width: previewBoxSize.width,
                                                  height: previewBoxSize.height,
                                                  child: CameraPreview(
                                                      _controller!),
                                                ),
                                              ),
                                            )
                                          : _cameraPermissionDenied
                                              ? Container(
                                                  color:
                                                      const Color(0xFF111C2D),
                                                  padding: EdgeInsets.symmetric(
                                                      horizontal: 20.w),
                                                  child: Center(
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .no_photography_outlined,
                                                          color: const Color(
                                                              0xFFFD990F),
                                                          size: 38.r,
                                                        ),
                                                        SizedBox(height: 10.h),
                                                        Text(
                                                          'Izin Kamera Belum Diberikan',
                                                          textAlign:
                                                              TextAlign.center,
                                                          style: TextStyle(
                                                            fontFamily:
                                                                'Plus Jakarta Sans',
                                                            color: Colors.white,
                                                            fontSize: 13.sp,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                          ),
                                                        ),
                                                        SizedBox(height: 6.h),
                                                        Text(
                                                          'Aplikasi memerlukan izin akses kamera untuk memindai dokumen fisik e-KTP.',
                                                          textAlign:
                                                              TextAlign.center,
                                                          style: TextStyle(
                                                            fontFamily:
                                                                'Plus Jakarta Sans',
                                                            color: Colors.white
                                                                .withOpacity(
                                                                    0.75),
                                                            fontSize: 11.sp,
                                                            fontWeight:
                                                                FontWeight.w500,
                                                          ),
                                                        ),
                                                        SizedBox(height: 12.h),
                                                        ElevatedButton(
                                                          onPressed:
                                                              _requestCameraPermissionAndInit,
                                                          style: ElevatedButton
                                                              .styleFrom(
                                                            backgroundColor:
                                                                const Color(
                                                                    0xFFFD990F),
                                                            foregroundColor:
                                                                Colors.white,
                                                            padding: EdgeInsets
                                                                .symmetric(
                                                                    horizontal:
                                                                        16.w,
                                                                    vertical:
                                                                        8.h),
                                                            shape:
                                                                RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          10.r),
                                                            ),
                                                          ),
                                                          child: Text(
                                                            _cameraPermissionPermanentlyDenied
                                                                ? 'Buka Pengaturan Kamera'
                                                                : 'Izinkan Kamera',
                                                            style: TextStyle(
                                                              fontFamily:
                                                                  'Plus Jakarta Sans',
                                                              fontSize: 11.5.sp,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                )
                                              : Container(
                                                  color:
                                                      const Color(0xFF111C2D),
                                                  child: Center(
                                                    child:
                                                        CircularProgressIndicator(
                                                      valueColor:
                                                          AlwaysStoppedAnimation<
                                                              Color>(
                                                        widget.loadingColor,
                                                      ),
                                                      strokeWidth: 2.5,
                                                    ),
                                                  ),
                                                ),

                                  // 3b. KTP Guide Overlay (Watermark, Text, Orange Corners, Laser Scan)
                                  // Jangan tampilkan watermark saat permission kamera ditolak agar tidak bertumpukan dengan teks dialog/tombol
                                  if (!_cameraPermissionDenied)
                                    IgnorePointer(
                                      child: AnimatedBuilder(
                                        animation: Listenable.merge([
                                          _laserAnimation,
                                          _liveTracker.listenable,
                                        ]),
                                        builder: (context, child) {
                                          final bool isCameraActive =
                                              _controller != null &&
                                                  _controller!
                                                      .value.isInitialized &&
                                                  !_isDisposed &&
                                                  _capturedFreezeFile == null;
                                          final snap = _liveTracker.snapshot;
                                          final CardCorners? trackedCorners =
                                              isCameraActive
                                                  ? _liveTracker
                                                      .interpolatedCorners()
                                                  : null;
                                          final KtpTrackingStatus activeStatus =
                                              isCameraActive
                                                  ? snap.status
                                                  : KtpTrackingStatus.searching;
                                          return CustomPaint(
                                            size: Size(cardWidth, cardHeight),
                                            painter:
                                                _KtpCardWatermarkAndGuidePainter(
                                              laserProgress:
                                                  _laserAnimation.value,
                                              isLocked: activeStatus ==
                                                  KtpTrackingStatus.locked,
                                              focusProgress: 0.0,
                                              showWatermark: !isCameraActive &&
                                                  _capturedFreezeFile == null,
                                              showLaser: widget.autoCapture &&
                                                  isCameraActive &&
                                                  activeStatus !=
                                                      KtpTrackingStatus.locked,
                                              cornerRadius: 20.r,
                                              trackedCorners: trackedCorners,
                                              trackingStatus: activeStatus,
                                            ),
                                          );
                                        },
                                      ),
                                    ),

                                  // 3c. Stabilized tracking badge
                                  if (!_cameraPermissionDenied &&
                                      _capturedFreezeFile == null)
                                    Positioned(
                                      top: 10.h,
                                      left: 0,
                                      right: 0,
                                      child: IgnorePointer(
                                        child: ValueListenableBuilder<
                                            KtpTrackingSnapshot>(
                                          valueListenable:
                                              _liveTracker.listenable,
                                          builder: (context, snap, _) {
                                            return Center(
                                              child: KtpTrackingStatusBadge(
                                                status: snap.status,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        SizedBox(height: 16.h),

                        // 4. "Panduan Pindai Maksimal" Info Card
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20.w),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 16.w,
                              vertical: 14.h,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFFFF),
                              borderRadius: BorderRadius.circular(18.r),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Card Header
                                Row(
                                  children: [
                                    SvgPicture.asset(
                                      'assets/icons/ic_lamp.svg',
                                      package: 'smart_id_extractor',
                                      width: 18.r,
                                      height: 18.r,
                                    ),
                                    SizedBox(width: 8.w),
                                    Text(
                                      'Panduan Pindai Maksimal',
                                      style: TextStyle(
                                        fontFamily: 'Plus Jakarta Sans',
                                        color: const Color(0xFF002245),
                                        fontSize: 14.sp,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(height: 10.h),

                                // Tip Item 1
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 17.r,
                                      height: 17.r,
                                      margin: EdgeInsets.only(top: 1.5.h),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF002245)
                                            .withOpacity(0.08),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: Text(
                                          '1',
                                          style: TextStyle(
                                            fontFamily: 'Plus Jakarta Sans',
                                            color: const Color(0xFF43474F),
                                            fontSize: 10.sp,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: 9.w),
                                    Expanded(
                                      child: Text(
                                        'Hindari kilatan sinar lampu langsung atau pantulan kaca hologram pada permukaan e-KTP.',
                                        style: TextStyle(
                                          fontFamily: 'Plus Jakarta Sans',
                                          color: const Color(0xFF43474F),
                                          fontSize: 11.8.sp,
                                          height: 1.35,
                                          fontWeight: FontWeight.w400,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(height: 8.h),

                                // Tip Item 2
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 17.r,
                                      height: 17.r,
                                      margin: EdgeInsets.only(top: 1.5.h),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF002245)
                                            .withOpacity(0.08),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: Text(
                                          '2',
                                          style: TextStyle(
                                            fontFamily: 'Plus Jakarta Sans',
                                            color: const Color(0xFF43474F),
                                            fontSize: 10.sp,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: 9.w),
                                    Expanded(
                                      child: Text(
                                        'Letakkan e-KTP di atas bidang datar dengan latar belakang gelap kontras.',
                                        style: TextStyle(
                                          fontFamily: 'Plus Jakarta Sans',
                                          color: const Color(0xFF43474F),
                                          fontSize: 11.8.sp,
                                          height: 1.35,
                                          fontWeight: FontWeight.w400,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),

                        SizedBox(height: 10.h),
                      ],
                    ),
                  ),
                ),

                // 5. Fixed Bottom Section: Shutter Row & Privacy Note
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
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 28.w),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Galeri Button
                            _buildSvgActionButton(
                              svgPath: 'assets/icons/ic_galeri.svg',
                              label: 'Galeri',
                              onTap: _pickFromGallery,
                            ),

                            // Center Orange Shutter Button
                            GestureDetector(
                              onTap: () => _triggerCapture(isAuto: false),
                              child: Container(
                                width: 80.r,
                                height: 80.r,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color:
                                      const Color(0xFFFD990F).withOpacity(0.18),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFFFD990F)
                                          .withOpacity(0.22),
                                      blurRadius: 16.r,
                                      spreadRadius: 2.r,
                                      offset: Offset(0, 3.h),
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: Container(
                                  width: 66.r,
                                  height: 66.r,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Color(0xFF002245),
                                  ),
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: 56.r,
                                    height: 56.r,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFFFD990F),
                                    ),
                                    alignment: Alignment.center,
                                    child: SvgPicture.asset(
                                      'assets/icons/ic_camera.svg',
                                      package: 'smart_id_extractor',
                                      width: 26.r,
                                      height: 26.r,
                                      colorFilter: const ColorFilter.mode(
                                        Color(0xFFFFFFFF),
                                        BlendMode.srcIn,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Isi Manual Button
                            _buildSvgActionButton(
                              svgPath: 'assets/icons/ic_note.svg',
                              label: 'Isi Manual',
                              onTap: () {
                                if (widget.onManualInput != null) {
                                  widget.onManualInput!();
                                } else {
                                  Navigator.of(context).pop();
                                }
                              },
                            ),
                          ],
                        ),
                      ),

                      SizedBox(height: 14.h),

                      // 6. Security & Privacy Note Footer
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 28.w),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 13.sp,
                              color: const Color(0xFF43474F).withOpacity(0.85),
                            ),
                            SizedBox(width: 5.w),
                            Text(
                              'KEBIJAKAN PRIVASI',
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                color: const Color(0xFF43474F),
                                fontSize: 10.sp,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 7. Processing Loading Screen (Simpel: Circle loading dibungkus container)
          if (_isCapturing)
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
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 32.r,
                          height: 32.r,
                          child: CircularProgressIndicator(
                            valueColor: AlwaysStoppedAnimation<Color>(
                              widget.loadingColor,
                            ),
                            strokeWidth: 3.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSvgActionButton({
    required String svgPath,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48.r,
            height: 48.r,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(
                color: const Color(0xFF002245).withOpacity(0.08),
                width: 1.r,
              ),
            ),
            alignment: Alignment.center,
            child: SvgPicture.asset(
              svgPath,
              package: 'smart_id_extractor',
              width: 22.r,
              height: 22.r,
              colorFilter: const ColorFilter.mode(
                Color(0xFF002245),
                BlendMode.srcIn,
              ),
            ),
          ),
          SizedBox(height: 7.h),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              color: const Color(0xFF002245),
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Custom painter for the KTP Card watermark guide, translucent KTP layout,
/// amber glowing corner brackets, and scanning laser line.
class _KtpCardWatermarkAndGuidePainter extends CustomPainter {
  final double laserProgress;
  final bool isLocked;
  final double focusProgress;
  final bool showWatermark;
  final bool showLaser;
  final double cornerRadius;
  final CardCorners? trackedCorners;
  final KtpTrackingStatus trackingStatus;

  _KtpCardWatermarkAndGuidePainter({
    required this.laserProgress,
    required this.isLocked,
    this.focusProgress = 0.0,
    this.showWatermark = false,
    this.showLaser = true,
    this.cornerRadius = 20.0,
    this.trackedCorners,
    this.trackingStatus = KtpTrackingStatus.searching,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final Rect cardRect = Offset.zero & size;
    final rrect =
        RRect.fromRectAndRadius(cardRect, Radius.circular(cornerRadius));

    // Outer subtle card frame with clear border for KTP positioning
    final Paint cardBorderPaint = Paint()
      ..color = const Color(0xFF002245).withOpacity(0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRRect(rrect, cardBorderPaint);

    if (showWatermark) {
      // 1. Semi-translucent KTP Card Body with soft blue-grey tint & shadow
      final Paint cardBgPaint = Paint()
        ..color = const Color(0xFF90B5D8).withOpacity(0.55)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(rrect, cardBgPaint);

      // 2. KTP Text Header ("REPUBLIK INDONESIA" & "PROVINSI DKI JAKARTA")
      final TextPainter headerPainter = TextPainter(
        text: const TextSpan(
          text: 'REPUBLIK INDONESIA\n',
          style: TextStyle(
            color: Color(0xFF1E3A5F),
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            height: 1.25,
          ),
          children: [
            TextSpan(
              text: 'PROVINSI ANDA',
              style: TextStyle(
                color: Color(0xFF2C4A6F),
                fontSize: 7.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      );
      headerPainter.layout(maxWidth: size.width);
      headerPainter.paint(
        canvas,
        Offset((size.width - headerPainter.width) / 2, size.height * 0.08),
      );

      // 3. KTP Text placeholder bars (representing NIK, Name, Address lines)
      final Paint linePaint = Paint()
        ..color = const Color(0xFF6B8BAA).withOpacity(0.70)
        ..style = PaintingStyle.fill;

      const double leftMargin = 16.0;
      final double textStartY = size.height * 0.38;
      const double lineHeight = 5.5;
      const double lineSpacing = 10.0;
      final List<double> lineWidths = [
        size.width * 0.28,
        size.width * 0.36,
        size.width * 0.32,
        size.width * 0.23,
      ];

      for (int i = 0; i < lineWidths.length; i++) {
        final lineRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            leftMargin,
            textStartY + (i * lineSpacing),
            lineWidths[i],
            lineHeight,
          ),
          const Radius.circular(3),
        );
        canvas.drawRRect(lineRect, linePaint);
      }

      // 4. Subtle center chip / qr watermark icon
      final Paint chipPaint = Paint()
        ..color = Colors.white.withOpacity(0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      final double chipCenterX = size.width * 0.44;
      final double chipCenterY = size.height * 0.48;
      final Rect chipRect = Rect.fromCenter(
        center: Offset(chipCenterX, chipCenterY),
        width: 18,
        height: 18,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(chipRect, const Radius.circular(4)),
        chipPaint,
      );

      // 5. Photo Box on the right side
      final double photoWidth = size.width * 0.18;
      final double photoHeight = size.height * 0.32;
      final double photoLeft = size.width - photoWidth - 18.0;
      final double photoTop = size.height * 0.36;

      final RRect photoRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(photoLeft, photoTop, photoWidth, photoHeight),
        const Radius.circular(10),
      );

      // Photo Box Background (White translucent card)
      canvas.drawRRect(
        photoRRect,
        Paint()
          ..color = Colors.white.withOpacity(0.85)
          ..style = PaintingStyle.fill,
      );

      // Avatar Icon Placeholder inside Photo Box
      final Paint avatarPaint = Paint()
        ..color = const Color(0xFF7E97AF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;

      final Offset avatarHeadCenter = Offset(
        photoLeft + photoWidth / 2,
        photoTop + photoHeight * 0.36,
      );
      canvas.drawCircle(avatarHeadCenter, 6.5, avatarPaint);

      final Path avatarBodyPath = Path()
        ..addArc(
          Rect.fromCenter(
            center: Offset(
                photoLeft + photoWidth / 2, photoTop + photoHeight * 0.72),
            width: 18,
            height: 14,
          ),
          pi,
          pi,
        );
      canvas.drawPath(avatarBodyPath, avatarPaint);

      // Photo signature line beneath avatar
      canvas.drawLine(
        Offset(photoLeft + 6, photoTop + photoHeight - 5),
        Offset(photoLeft + photoWidth - 6, photoTop + photoHeight - 5),
        Paint()
          ..color = const Color(0xFFD4A373)
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );

      // 6. Bottom Text Placeholders: "BERLAKU SEUMUR HIDUP" & "JAKARTA, 12-04-2018"
      final TextPainter bottomTextLeft = TextPainter(
        text: const TextSpan(
          text: 'BERLAKU SEUMUR HIDUP',
          style: TextStyle(
            color: Color(0xFF2C4A6F),
            fontSize: 6.8,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      bottomTextLeft.paint(
        canvas,
        Offset(leftMargin, size.height - 18),
      );

      final TextPainter bottomTextRight = TextPainter(
        text: const TextSpan(
          text: 'DAERAH, 00-00-0000',
          style: TextStyle(
            color: Color(0xFF2C4A6F),
            fontSize: 6.8,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      bottomTextRight.paint(
        canvas,
        Offset(size.width - bottomTextRight.width - 18, size.height - 18),
      );
    }

    final bool hasTrackedQuad =
        trackingStatus != KtpTrackingStatus.searching && trackedCorners != null;

    // 7. Live KTP Photo Target Box (tampil hanya saat searching / belum terdeteksi)
    if (!hasTrackedQuad) {
      // Ukuran diperkecil agar pas dan proporsional dengan pasfoto fisik e-KTP
      final double livePhotoWidth = size.width * 0.200;
      final double livePhotoHeight = size.height * 0.400;
      final double livePhotoLeft = size.width * 0.715;
      final double livePhotoTop = size.height * 0.300;

      final RRect livePhotoRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
            livePhotoLeft, livePhotoTop, livePhotoWidth, livePhotoHeight),
        Radius.circular(8.0 * (cornerRadius / 20.0)),
      );

      // Glowing subtle target border
      final Paint photoBoxBorder = Paint()
        ..color = const Color(0xFFFD990F).withOpacity(0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * (cornerRadius / 20.0);
      canvas.drawRRect(livePhotoRRect, photoBoxBorder);

      // Subtle translucent background tint
      final Paint photoBoxBg = Paint()
        ..color = Colors.white.withOpacity(0.06)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(livePhotoRRect, photoBoxBg);

      // Minimal user avatar watermark in center of photo box
      final double photoCenterX = livePhotoLeft + (livePhotoWidth / 2.0);
      final double photoCenterY = livePhotoTop + (livePhotoHeight * 0.38);
      final Paint userSilhouettePaint = Paint()
        ..color = const Color(0xFFFD990F).withOpacity(0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawCircle(
          Offset(photoCenterX, photoCenterY), 8.0, userSilhouettePaint);

      final Path userSilhouetteBody = Path()
        ..addArc(
          Rect.fromCenter(
            center: Offset(photoCenterX, photoCenterY + 14.0),
            width: 18,
            height: 13,
          ),
          pi,
          pi,
        );
      canvas.drawPath(userSilhouetteBody, userSilhouettePaint);
    }

    // 7. Glowing Orange Scanning Laser Line (Horizontal laser across the card)
    // Dibuat lebih tipis dan pudar/soft agar tidak mengganggu pandangan
    if (showLaser) {
      final double laserY = size.height * (0.15 + (laserProgress * 0.70));
      final Paint laserLinePaint = Paint()
        ..shader = const LinearGradient(
          colors: [
            Colors.transparent,
            Color(0x99FD990F),
            Color(0xCCFBBF24),
            Color(0x99FD990F),
            Colors.transparent,
          ],
          stops: [0.0, 0.25, 0.5, 0.75, 1.0],
        ).createShader(Rect.fromLTWH(0, laserY, size.width, 1.5))
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;

      final Paint laserGlowPaint = Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            const Color(0xFFFD990F).withOpacity(0.12),
            const Color(0xFFFD990F).withOpacity(0.12),
            Colors.transparent,
          ],
          stops: const [0.0, 0.2, 0.8, 1.0],
        ).createShader(Rect.fromLTWH(0, laserY - 4, size.width, 8))
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(
        Offset(12, laserY),
        Offset(size.width - 12, laserY),
        laserGlowPaint,
      );
      canvas.drawLine(
        Offset(12, laserY),
        Offset(size.width - 12, laserY),
        laserLinePaint,
      );
    }

    // 8. High-visibility Orange Corner Brackets (dynamic KTP quad when tracked)
    if (hasTrackedQuad) {
      drawTrackedKtpQuadBrackets(
        canvas,
        trackedCorners!,
        isLocked: isLocked || trackingStatus == KtpTrackingStatus.locked,
        cornerRadius: cornerRadius,
      );
    } else {
      drawStaticKtpCornerBrackets(
        canvas,
        size,
        cornerRadius: cornerRadius,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _KtpCardWatermarkAndGuidePainter oldDelegate) {
    return oldDelegate.laserProgress != laserProgress ||
        oldDelegate.isLocked != isLocked ||
        oldDelegate.focusProgress != focusProgress ||
        oldDelegate.showWatermark != showWatermark ||
        oldDelegate.showLaser != showLaser ||
        oldDelegate.trackedCorners != trackedCorners ||
        oldDelegate.trackingStatus != trackingStatus;
  }
}
