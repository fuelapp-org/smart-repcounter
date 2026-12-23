import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../services/video_analysis_service.dart';

/// ViewModel della schermata di analisi video asincrona (upload/registrazione → backend).
class VideoAnalysisViewModel extends ChangeNotifier {
  VideoAnalysisViewModel({
    VideoAnalysisService? service,
    ImagePicker? picker,
  })  : _service = service ?? VideoAnalysisService(),
        _picker = picker ?? ImagePicker();

  final VideoAnalysisService _service;
  final ImagePicker _picker;
  bool _isDisposed = false;

  File? _selectedVideo;
  String _selectedExercise = 'squats';
  bool _isAnalyzing = false;
  VideoAnalysisResult? _result;
  String? _errorMessage;
  VideoPlayerController? _videoController;

  // Getters
  File? get selectedVideo => _selectedVideo;
  String get selectedExercise => _selectedExercise;
  bool get isAnalyzing => _isAnalyzing;
  VideoAnalysisResult? get result => _result;
  String? get errorMessage => _errorMessage;
  VideoPlayerController? get videoController => _videoController;
  bool get isVideoInitialized => _videoController?.value.isInitialized ?? false;
  bool get isPlaying => _videoController?.value.isPlaying ?? false;

  void selectExercise(String exerciseId) {
    if (_selectedExercise == exerciseId) return;
    _selectedExercise = exerciseId;
    _result = null;
    _errorMessage = null;
    _safeNotify();
  }

  Future<void> pickVideoFromGallery() async {
    await _pickVideo(ImageSource.gallery);
  }

  Future<void> recordVideo() async {
    await _pickVideo(ImageSource.camera);
  }

  Future<void> _pickVideo(ImageSource source) async {
    try {
      final picked = await _picker.pickVideo(source: source);
      if (picked == null) return;

      final file = File(picked.path);
      _selectedVideo = file;
      _result = null;
      _errorMessage = null;
      await _initController(file);
      _safeNotify();
    } catch (e) {
      _errorMessage = 'Impossibile selezionare il video: $e';
      _safeNotify();
    }
  }

  Future<void> _initController(File file) async {
    await _disposeController();
    final controller = VideoPlayerController.file(file);
    _videoController = controller;
    controller.addListener(_onPlayerTick);
    try {
      await controller.initialize();
    } catch (e) {
      _errorMessage = 'Impossibile riprodurre il video selezionato: $e';
    }
  }

  void _onPlayerTick() {
    _safeNotify();
  }

  Future<void> togglePlayPause() async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
    _safeNotify();
  }

  Future<void> seekToSecond(double sec) async {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    final duration = controller.value.duration;
    final rawMs = (sec * 1000).round();
    final clampedMs = rawMs.clamp(0, duration.inMilliseconds);
    await controller.seekTo(Duration(milliseconds: clampedMs));
    await controller.play();
    _safeNotify();
  }

  Future<void> analyzeSelectedVideo({
    required String wsUrl,
    String? targetOverride,
  }) async {
    final video = _selectedVideo;
    if (video == null || _isAnalyzing) return;

    final baseUrl = VideoAnalysisService.httpBaseUrlFromWsUrl(wsUrl);
    final target = targetOverride ??
        (wsUrl.trim().toLowerCase().startsWith('wss://') ? 'cloud' : 'edge');

    _isAnalyzing = true;
    _result = null;
    _errorMessage = null;
    _safeNotify();

    try {
      final res = await _service.analyzeVideo(
        videoFile: video,
        exercise: _selectedExercise,
        baseUrl: baseUrl,
        target: target,
      );
      _result = res;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isAnalyzing = false;
      _safeNotify();
    }
  }

  Future<void> reset() async {
    await _disposeController();
    _selectedVideo = null;
    _result = null;
    _errorMessage = null;
    _isAnalyzing = false;
    _safeNotify();
  }

  Future<void> _disposeController() async {
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      controller.removeListener(_onPlayerTick);
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      controller.removeListener(_onPlayerTick);
      controller.dispose();
    }
    super.dispose();
  }
}
