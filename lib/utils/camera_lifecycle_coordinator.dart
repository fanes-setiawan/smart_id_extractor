import 'package:camera/camera.dart';

/// Coordinates camera acquisition and disposal across screen/step transitions
/// so a newly mounted camera widget waits for the previous Android Camera2/CameraX
/// session to finish closing before opening the same physical camera.
class CameraLifecycleCoordinator {
  CameraLifecycleCoordinator._();

  static Future<void>? _pendingRelease;

  static Future<void> release(CameraController? controller) {
    if (controller == null) return _pendingRelease ?? Future<void>.value();

    final Future<void> prev = _pendingRelease ?? Future<void>.value();
    final Future<void> releaseFuture = prev.catchError((_) {}).then((_) async {
      try {
        if (controller.value.isInitialized &&
            controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (_) {}
      try {
        await controller.dispose();
      } catch (_) {}
      // Allow Android Camera2 HAL to transition from CLOSING -> CLOSED before next open
      await Future<void>.delayed(const Duration(milliseconds: 220));
    });

    _pendingRelease = releaseFuture;
    releaseFuture.whenComplete(() {
      if (identical(_pendingRelease, releaseFuture)) {
        _pendingRelease = null;
      }
    });
    return releaseFuture;
  }

  static Future<void> waitForPendingRelease() async {
    final pending = _pendingRelease;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
  }

  /// Opens [description] trying [presets] in order, waiting for any in-flight
  /// release and cleaning up failed controllers before falling back.
  static Future<CameraController> openWithFallback({
    required CameraDescription description,
    required List<ResolutionPreset> presets,
    bool enableAudio = false,
    ImageFormatGroup? imageFormatGroup,
    bool Function()? isAborted,
  }) async {
    await waitForPendingRelease();

    Object? lastError;
    for (int i = 0; i < presets.length; i++) {
      if (isAborted != null && isAborted()) {
        throw StateError('Camera initialization aborted');
      }

      final controller = CameraController(
        description,
        presets[i],
        enableAudio: enableAudio,
        imageFormatGroup: imageFormatGroup,
      );

      try {
        await controller.initialize();
        if (isAborted != null && isAborted()) {
          await release(controller);
          throw StateError('Camera initialization aborted');
        }
        return controller;
      } catch (e) {
        lastError = e;
        await release(controller);
        if (i + 1 < presets.length) {
          await Future<void>.delayed(const Duration(milliseconds: 180));
        }
      }
    }

    throw lastError ?? StateError('Failed to initialize camera');
  }
}
