import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../models/exercise_item.dart';
import '../models/pose_result.dart';
import '../models/user_profile.dart';
import '../models/workout_session.dart';
import '../services/camera_service.dart';
import '../services/websocket_service.dart';
import '../utils/constants.dart';
import '../utils/frame_encoder.dart';

/// ViewModel principale: coordina auth demo, esercizi, profilo, stats, CameraX e WebSocket.
class WorkoutViewModel extends ChangeNotifier {
  WorkoutViewModel({
    CameraService? cameraService,
    WebSocketService? webSocketService,
  })  : _cameraService = cameraService ?? CameraService(),
        _webSocketService = webSocketService ?? WebSocketService() {
    _wsSubscription = _webSocketService.events.listen(_handleWsEvent);
  }

  final CameraService _cameraService;
  final WebSocketService _webSocketService;
  StreamSubscription<WsServerEvent>? _wsSubscription;
  Timer? _inFlightTimeoutTimer;
  bool _isDisposed = false;

  bool _isDemoAuth = false;
  bool _isLoginMode = true;
  int _selectedTabIndex = 0;
  ExerciseItem? _selectedExercise;

  // Stato CameraX
  bool _isCameraLoading = false;
  bool _isLocalStreamActive = false;
  String? _cameraError;
  int _localFrameCount = 0;
  int _framesSinceLastFpsTick = 0;
  DateTime? _lastFpsTick;
  double _localFps = 0;
  String? _lastFrameResolution;

  // Stato WebSocket e analisi real-time
  String _wsUrl = AppConstants.defaultEdgeWsUrl;
  bool _isWsConnecting = false;
  String? _wsError;
  String? _healthStatus;
  String _sessionId = _generateSessionId();
  int _nextFrameId = 0;
  bool _isFrameInFlight = false;
  bool _isEncodingFrame = false;
  int _droppedFrames = 0;

  PoseResult? _lastPoseResult;
  String? _activeModeUsed;
  double? _lastRttMs;
  double? _lastInferenceMs;
  double? _lastNetworkOverheadMs;
  int? _lastPayloadBytes;
  double? _lastPingRttMs;
  int _liveReps = 0;
  int _liveErrors = 0;
  String _liveState = 'IDLE';
  String _liveFeedback = '';

  final List<ExerciseItem> _exercises = const [
    ExerciseItem(
      id: 'pull_ups',
      name: 'Trazioni',
      subtitle: 'Trazione verticale alla sbarra',
      muscleGroup: 'Dorso e bicipiti',
    ),
    ExerciseItem(
      id: 'push_ups',
      name: 'Piegamenti',
      subtitle: 'Spinta orizzontale a corpo libero',
      muscleGroup: 'Petto, spalle e tricipiti',
    ),
    ExerciseItem(
      id: 'squats',
      name: 'Squat',
      subtitle: 'Piegamento sulle gambe a corpo libero',
      muscleGroup: 'Quadricipiti e glutei',
    ),
    ExerciseItem(
      id: 'curls',
      name: 'Curl',
      subtitle: 'Flessione delle braccia con manubri',
      muscleGroup: 'Bicipiti e avambracci',
    ),
  ];

  UserProfile _userProfile = const UserProfile(
    name: 'Utente Demo',
    email: 'demo@smartrepcounter.local',
    gender: 'Maschio',
    heightCm: 175,
    weightKg: 65,
  );

  final WorkoutStats _stats = const WorkoutStats(
    daysUsed: 12,
    totalSessions: 18,
    totalReps: 540,
    weeklyActivity: [
      DailyActivity(dayLabel: 'Lun', reps: 45),
      DailyActivity(dayLabel: 'Mar', reps: 30),
      DailyActivity(dayLabel: 'Mer', reps: 60),
      DailyActivity(dayLabel: 'Gio', reps: 0),
      DailyActivity(dayLabel: 'Ven', reps: 75),
      DailyActivity(dayLabel: 'Sab', reps: 50),
      DailyActivity(dayLabel: 'Dom', reps: 40),
    ],
  );

  // Getters UI / Profilo / Stats
  bool get isDemoAuth => _isDemoAuth;
  bool get isLoginMode => _isLoginMode;
  int get selectedTabIndex => _selectedTabIndex;
  List<ExerciseItem> get exercises => List.unmodifiable(_exercises);
  ExerciseItem? get selectedExercise => _selectedExercise;
  UserProfile get userProfile => _userProfile;
  WorkoutStats get stats => _stats;

  // Getters CameraX
  CameraController? get cameraController => _cameraService.controller;
  bool get isCameraLoading => _isCameraLoading;
  bool get isCameraReady => _cameraService.isInitialized && !_isCameraLoading;
  bool get isLocalStreamActive => _isLocalStreamActive;
  bool get canSwitchCamera => _cameraService.canSwitchCamera;
  String? get cameraError => _cameraError;
  int get localFrameCount => _localFrameCount;
  double get localFps => _localFps;
  String? get lastFrameResolution => _lastFrameResolution;

  // Getters WebSocket / Risultati live
  String get wsUrl => _wsUrl;
  bool get isWsConnected => _webSocketService.isConnected;
  bool get isWsConnecting => _isWsConnecting;
  String? get wsError => _wsError;
  String? get healthStatus => _healthStatus;
  String get sessionId => _sessionId;
  int get droppedFrames => _droppedFrames;
  PoseResult? get lastPoseResult => _lastPoseResult;
  String? get activeModeUsed => _activeModeUsed;
  double? get lastRttMs => _lastRttMs;
  double? get lastInferenceMs => _lastInferenceMs;
  double? get lastNetworkOverheadMs => _lastNetworkOverheadMs;
  int? get lastPayloadBytes => _lastPayloadBytes;
  double? get lastPingRttMs => _lastPingRttMs;
  int get liveReps => _liveReps;
  int get liveErrors => _liveErrors;
  String get liveState => _liveState;
  String get liveFeedback => _liveFeedback;

  static String _generateSessionId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return 'sess-$now';
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void setLoginMode(bool isLogin) {
    if (_isLoginMode == isLogin) return;
    _isLoginMode = isLogin;
    _safeNotify();
  }

  void enterDemoMode({String? name, String? email}) {
    final trimmedName = name?.trim() ?? '';
    final trimmedEmail = email?.trim() ?? '';

    _userProfile = _userProfile.copyWith(
      name: trimmedName.isNotEmpty ? trimmedName : _userProfile.name,
      email: trimmedEmail.isNotEmpty ? trimmedEmail : _userProfile.email,
    );
    _isDemoAuth = true;
    _selectedTabIndex = 0;
    _safeNotify();
  }

  void exitDemoMode() {
    _isDemoAuth = false;
    _safeNotify();
  }

  void selectTab(int index) {
    if (index == 2) {
      exitDemoMode();
      return;
    }
    if (_selectedTabIndex == index) return;
    _selectedTabIndex = index;
    _safeNotify();
  }

  void selectExercise(ExerciseItem exercise) {
    final changed = _selectedExercise?.id != exercise.id;
    _selectedExercise = exercise;
    if (changed) {
      _resetLiveMetrics();
      _sessionId = _generateSessionId();
      if (_webSocketService.isConnected) {
        _webSocketService.sendReset(_sessionId);
      }
    }
    _safeNotify();
  }

  void updateProfile({
    String? gender,
    int? heightCm,
    int? weightKg,
  }) {
    _userProfile = _userProfile.copyWith(
      gender: gender,
      heightCm: heightCm,
      weightKg: weightKg,
    );
    _safeNotify();
  }

  // --- CameraX ---

  Future<void> initializeCamera() async {
    if (_isCameraLoading) return;
    _isCameraLoading = true;
    _cameraError = null;
    _resetStreamMetrics();
    _safeNotify();

    try {
      await _cameraService.initialize();
    } on CameraException catch (e) {
      _cameraError = _formatCameraError(e);
    } catch (_) {
      _cameraError = 'Impossibile inizializzare la fotocamera.';
    } finally {
      _isCameraLoading = false;
      _safeNotify();
    }
  }

  Future<void> switchCamera() async {
    if (_isCameraLoading || !_cameraService.canSwitchCamera) return;
    _isCameraLoading = true;
    _cameraError = null;
    _resetStreamMetrics();
    _safeNotify();

    try {
      await _cameraService.switchCamera();
    } on CameraException catch (e) {
      _cameraError = _formatCameraError(e);
    } catch (_) {
      _cameraError = 'Impossibile cambiare fotocamera.';
    } finally {
      _isCameraLoading = false;
      _safeNotify();
    }
  }

  /// Avvia o ferma l'acquisizione frame CameraX.
  /// Se il WebSocket è connesso, invia i frame JPEG (con backpressure: 1 frame in volo).
  Future<void> toggleLocalStream() async {
    if (!isCameraReady) return;

    try {
      if (_isLocalStreamActive) {
        await _cameraService.stopImageStream();
        _isLocalStreamActive = false;
        _localFps = 0;
        _clearInFlightFlag();
        _safeNotify();
      } else {
        _resetStreamMetrics();
        _lastFpsTick = DateTime.now();
        _isLocalStreamActive = true;
        _safeNotify();

        await _cameraService.startImageStream(_onCameraFrame);
      }
    } on CameraException catch (e) {
      _isLocalStreamActive = false;
      _cameraError = _formatCameraError(e);
      _safeNotify();
    }
  }

  void _onCameraFrame(CameraImage image) {
    _localFrameCount++;
    _framesSinceLastFpsTick++;
    _lastFrameResolution ??= '${image.width}x${image.height}';

    final now = DateTime.now();
    final lastTick = _lastFpsTick;
    if (lastTick == null) {
      _lastFpsTick = now;
    } else {
      final elapsedMs = now.difference(lastTick).inMilliseconds;
      if (elapsedMs >= 1000) {
        _localFps = (_framesSinceLastFpsTick * 1000) / elapsedMs;
        _framesSinceLastFpsTick = 0;
        _lastFpsTick = now;
        _lastFrameResolution = '${image.width}x${image.height}';
        _safeNotify();
      }
    }

    if (!_webSocketService.isConnected) return;

    // Backpressure obbligatoria (docs/protocol.md): max 1 frame in volo alla volta.
    if (_isFrameInFlight || _isEncodingFrame) {
      _droppedFrames++;
      return;
    }

    final exercise = _selectedExercise;
    if (exercise == null) return;

    unawaited(_encodeAndSendFrame(image, exercise.id));
  }

  Future<void> _encodeAndSendFrame(CameraImage image, String exerciseId) async {
    _isEncodingFrame = true;
    try {
      final jpegBytes = await encodeCameraImageToJpeg(image);
      if (jpegBytes == null ||
          !_isLocalStreamActive ||
          !_webSocketService.isConnected ||
          _isDisposed) {
        return;
      }

      final sensor = _cameraService.sensorOrientation;
      final normalizedRotation = _normalizeRotationDeg(sensor);
      final isMirrored =
          _cameraService.lensDirection == CameraLensDirection.front;

      _isFrameInFlight = true;
      _startInFlightTimeout();

      _webSocketService.sendFrame(
        sessionId: _sessionId,
        userId: _userProfile.email,
        exercise: exerciseId,
        frameId: _nextFrameId++,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        imageB64: base64Encode(jpegBytes),
        rotationDeg: normalizedRotation,
        isMirrored: isMirrored,
      );
    } catch (e) {
      _clearInFlightFlag();
      _wsError = 'Errore codifica/invio frame: $e';
      _safeNotify();
    } finally {
      _isEncodingFrame = false;
    }
  }

  int _normalizeRotationDeg(int sensorOrientation) {
    final normalized = ((sensorOrientation % 360) + 360) % 360;
    return switch (normalized) {
      90 => 90,
      180 => 180,
      270 => 270,
      _ => 0,
    };
  }

  void _startInFlightTimeout() {
    _inFlightTimeoutTimer?.cancel();
    _inFlightTimeoutTimer = Timer(AppConstants.wsRequestTimeout, () {
      if (_isFrameInFlight) {
        _isFrameInFlight = false;
        _wsError = 'Timeout risposta backend.';
        _safeNotify();
      }
    });
  }

  void _clearInFlightFlag() {
    _inFlightTimeoutTimer?.cancel();
    _inFlightTimeoutTimer = null;
    _isFrameInFlight = false;
  }

  // --- WebSocket ---

  void setWsUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty || trimmed == _wsUrl) return;
    _wsUrl = trimmed;
    _wsError = null;
    _safeNotify();
  }

  Future<void> checkBackendHealth() async {
    _wsError = null;
    _healthStatus = 'Controllo...';
    _safeNotify();

    try {
      final data = await _webSocketService.checkHealth(_wsUrl);
      final mode = data['mode_label'] ?? '?';
      final poseReady = data['pose_ready'] == true ? 'pronto' : 'no mediapipe';
      _healthStatus = 'OK ($mode, $poseReady)';
    } catch (e) {
      _healthStatus = null;
      _wsError = 'Healthcheck fallito: $e';
    }
    _safeNotify();
  }

  Future<void> connectWebSocket() async {
    if (_isWsConnecting) return;
    _isWsConnecting = true;
    _wsError = null;
    _safeNotify();

    try {
      await _webSocketService.connect(_wsUrl);
      _sessionId = _generateSessionId();
      _resetLiveMetrics();
      _webSocketService.sendPing();
    } catch (e) {
      _wsError = 'Connessione WebSocket fallita: $e';
    } finally {
      _isWsConnecting = false;
      _safeNotify();
    }
  }

  Future<void> disconnectWebSocket({bool notify = true}) async {
    _clearInFlightFlag();
    await _webSocketService.disconnect();
    _activeModeUsed = null;
    _lastPingRttMs = null;
    if (notify) {
      _safeNotify();
    }
  }

  void sendPing() {
    if (!_webSocketService.isConnected) return;
    _webSocketService.sendPing();
  }

  void sendSessionReset() {
    _resetLiveMetrics();
    _wsError = null;
    if (_webSocketService.isConnected) {
      _webSocketService.sendReset(_sessionId);
    }
    _safeNotify();
  }

  void _handleWsEvent(WsServerEvent event) {
    switch (event) {
      case WsResultEvent(:final result):
        _clearInFlightFlag();
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rtt = math.max(0, nowMs - result.clientTsMs).toDouble();
        _lastPoseResult = result;
        _activeModeUsed = result.modeUsed;
        _lastRttMs = rtt;
        _lastInferenceMs = result.inferenceMs;
        _lastNetworkOverheadMs = math.max(0, rtt - result.inferenceMs);
        _lastPayloadBytes = result.payloadBytes;
        _liveReps = result.reps;
        _liveErrors = result.errors;
        _liveState = result.state;
        _liveFeedback = result.feedback;
        _wsError = null;
        _safeNotify();

      case WsPongEvent(:final pong):
        _activeModeUsed = pong.modeUsed;
        final clientTs = pong.clientTsMs;
        if (clientTs != null) {
          _lastPingRttMs =
              math.max(0, DateTime.now().millisecondsSinceEpoch - clientTs)
                  .toDouble();
        }
        _safeNotify();

      case WsResetOkEvent():
        _resetLiveMetrics();
        _wsError = null;
        _safeNotify();

      case WsErrorEvent(:final error):
        _clearInFlightFlag();
        _activeModeUsed = error.modeUsed;
        _wsError = '[${error.code}] ${error.message}';
        _safeNotify();

      case WsDisconnectedEvent(:final reason):
        _clearInFlightFlag();
        _activeModeUsed = null;
        if (reason != null && reason.isNotEmpty) {
          _wsError = 'WebSocket disconnesso: $reason';
        }
        _safeNotify();
    }
  }

  void _resetStreamMetrics() {
    _isLocalStreamActive = false;
    _localFrameCount = 0;
    _framesSinceLastFpsTick = 0;
    _lastFpsTick = null;
    _localFps = 0;
    _lastFrameResolution = null;
    _droppedFrames = 0;
    _clearInFlightFlag();
  }

  void _resetLiveMetrics() {
    _nextFrameId = 0;
    _droppedFrames = 0;
    _lastPoseResult = null;
    _lastRttMs = null;
    _lastInferenceMs = null;
    _lastNetworkOverheadMs = null;
    _lastPayloadBytes = null;
    _liveReps = 0;
    _liveErrors = 0;
    _liveState = 'IDLE';
    _liveFeedback = '';
  }

  String _formatCameraError(CameraException e) {
    return switch (e.code) {
      'CameraAccessDenied' =>
        'Permesso fotocamera negato. Abilitalo dalle impostazioni.',
      'CameraAccessDeniedWithoutPrompt' =>
        'Permesso fotocamera disabilitato. Abilitalo dalle impostazioni.',
      'CameraAccessRestricted' =>
        'Accesso alla fotocamera limitato dal sistema.',
      'no_camera' => 'Nessuna fotocamera disponibile sul dispositivo.',
      _ => e.description ?? 'Errore fotocamera (${e.code}).',
    };
  }

  Future<void> disposeCamera({bool notify = true}) async {
    _resetStreamMetrics();
    _cameraError = null;
    await _cameraService.dispose();
    if (notify) {
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _inFlightTimeoutTimer?.cancel();
    _wsSubscription?.cancel();
    _webSocketService.dispose();
    _cameraService.dispose();
    super.dispose();
  }
}
