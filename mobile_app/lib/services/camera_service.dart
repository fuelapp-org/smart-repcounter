import 'package:camera/camera.dart';

/// Servizio per la gestione della fotocamera (CameraX su Android, AVFoundation su iOS).
class CameraService {
  List<CameraDescription> _cameras = const [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;

  CameraController? get controller => _controller;
  bool get isInitialized => _controller?.value.isInitialized ?? false;
  bool get isStreamingImages => _controller?.value.isStreamingImages ?? false;
  bool get canSwitchCamera => _cameras.length > 1;
  CameraLensDirection? get lensDirection =>
      _controller?.description.lensDirection;
  int get sensorOrientation =>
      _controller?.description.sensorOrientation ?? 0;

  /// Inizializza la fotocamera preferendo quella frontale per il tracking postura.
  Future<void> initialize({
    CameraLensDirection preferredLens = CameraLensDirection.front,
    ResolutionPreset resolutionPreset = ResolutionPreset.medium,
  }) async {
    _cameras = await availableCameras();
    if (_cameras.isEmpty) {
      throw CameraException(
        'no_camera',
        'Nessuna fotocamera disponibile sul dispositivo.',
      );
    }

    final preferredIndex = _cameras.indexWhere(
      (camera) => camera.lensDirection == preferredLens,
    );
    _selectedCameraIndex = preferredIndex != -1 ? preferredIndex : 0;

    await _initializeController(resolutionPreset: resolutionPreset);
  }

  /// Passa tra fotocamera frontale e posteriore (se disponibili).
  Future<void> switchCamera({
    ResolutionPreset resolutionPreset = ResolutionPreset.medium,
  }) async {
    if (_cameras.length < 2) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _initializeController(resolutionPreset: resolutionPreset);
  }

  /// Avvia lo stream locale dei frame CameraX/AVFoundation (pronto per futuro WebSocket).
  Future<void> startImageStream(void Function(CameraImage image) onImage) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isStreamingImages) return;
    await controller.startImageStream(onImage);
  }

  /// Ferma lo stream dei frame se attivo.
  Future<void> stopImageStream() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isStreamingImages) {
      return;
    }
    await controller.stopImageStream();
  }

  Future<void> _initializeController({
    required ResolutionPreset resolutionPreset,
  }) async {
    await dispose();

    final controller = CameraController(
      _cameras[_selectedCameraIndex],
      resolutionPreset,
      enableAudio: false,
    );
    _controller = controller;

    try {
      await controller.initialize();
    } catch (_) {
      _controller = null;
      await controller.dispose();
      rethrow;
    }
  }

  /// Rilascia il controller della fotocamera e lo stream attivo.
  Future<void> dispose() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;

    if (controller.value.isInitialized && controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
    await controller.dispose();
  }
}
