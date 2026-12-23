import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/exercise_item.dart';
import '../models/pose_result.dart';
import '../models/user_profile.dart';
import '../models/workout_session.dart';
import '../services/audio_feedback_service.dart';
import '../services/auth_service.dart';
import '../services/camera_service.dart';
import '../services/firestore_service.dart';
import '../services/websocket_service.dart';
import '../utils/constants.dart';
import '../utils/frame_encoder.dart';

/// Stato ciclo di vita della sessione di allenamento.
enum SessionRunState { idle, running, paused, ended }

/// ViewModel principale: coordina Firebase Auth, esercizi, profilo, stats, CameraX e WebSocket.
class WorkoutViewModel extends ChangeNotifier {
  WorkoutViewModel({
    CameraService? cameraService,
    WebSocketService? webSocketService,
    AudioFeedbackService? audioService,
    AuthService? authService,
    FirestoreService? firestoreService,
  }) : _cameraService = cameraService ?? CameraService(),
       _webSocketService = webSocketService ?? WebSocketService(),
       _audioService = audioService ?? AudioFeedbackService(),
       _authService = authService ?? AuthService(),
       _firestoreService = firestoreService ?? FirestoreService() {
    _wsSubscription = _webSocketService.events.listen(_handleWsEvent);
    if (_authService.isAvailable) {
      _syncFirebaseUser(_authService.currentUser);
      _authSubscription = _authService.authStateChanges().listen((user) {
        _syncFirebaseUser(user);
        _safeNotify();
      });
    }
  }

  final CameraService _cameraService;
  final WebSocketService _webSocketService;
  final AudioFeedbackService _audioService;
  final AuthService _authService;
  final FirestoreService _firestoreService;
  StreamSubscription<WsServerEvent>? _wsSubscription;
  StreamSubscription<User?>? _authSubscription;
  Timer? _inFlightTimeoutTimer;
  bool _isDisposed = false;

  bool _isFirebaseAuthenticated = false;
  bool _isAuthLoading = false;
  String? _authError;
  String? _authMessage;
  bool _isLoginMode = true;
  int _selectedTabIndex = 0;
  ExerciseItem? _selectedExercise;

  // Stato CameraX
  bool _isCameraLoading = false;
  bool _isLocalStreamActive = false;
  SessionRunState _sessionRunState = SessionRunState.idle;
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
  final List<double> _rttSamplesMs = <double>[];
  bool _isSavingSummary = false;
  WsSummaryMessage? _lastSessionSummary;
  String? _summaryNotification;
  bool _lastSummarySaved = false;
  Completer<WsSummaryMessage?>? _pendingSummaryCompleter;

  // Controllo visibilita e inquadratura
  static const String framingAlertText =
      'Allontanati / Inquadra tutto il corpo';
  bool _isBodyInFrame = true;
  String? _framingWarningMessage;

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
    name: '',
    email: '',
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

  // Getters UI / Auth / Profilo / Stats
  bool get isAuthenticated => _isFirebaseAuthenticated;
  bool get isAuthLoading => _isAuthLoading;
  String? get authError => _authError;
  String? get authMessage => _authMessage;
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
  SessionRunState get sessionRunState => _sessionRunState;
  bool get isSessionRunning => _sessionRunState == SessionRunState.running;
  bool get isSessionPaused => _sessionRunState == SessionRunState.paused;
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
  bool get isSavingSummary => _isSavingSummary;
  WsSummaryMessage? get lastSessionSummary => _lastSessionSummary;
  String? get summaryNotification => _summaryNotification;
  bool get lastSummarySaved => _lastSummarySaved;
  double get averageRttMs => _rttSamplesMs.isEmpty
      ? (_lastRttMs ?? 0.0)
      : _rttSamplesMs.reduce((a, b) => a + b) / _rttSamplesMs.length;

  void clearSummaryNotification() {
    if (_summaryNotification == null) return;
    _summaryNotification = null;
    _safeNotify();
  }

  // Getters Audio & Inquadratura
  bool get isSoundEnabled => !_audioService.isMuted;
  bool get isBodyInFrame => _isBodyInFrame;
  String? get framingWarningMessage =>
      isBodyInFrame ? null : (_framingWarningMessage ?? framingAlertText);
  ExerciseType get selectedExerciseType =>
      ExerciseType.fromId(_selectedExercise?.id);

  static String _generateSessionId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return 'sess-$now';
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void toggleSound() {
    _audioService.toggleMute();
    _safeNotify();
  }

  /// Verifica che tutti i giunti chiave dell'esercizio attivo siano visibili
  /// (`visibility >= 0.5`) e ben dentro i margini normalizzati `[0.03, 0.97]`.
  bool checkBodyInFrame(PoseResult result, ExerciseType exercise) {
    if (!result.isBodyInFrame) return false;
    if (!result.poseDetected || result.landmarks.isEmpty) return false;

    final byId = <int, PoseLandmark>{
      for (final lm in result.landmarks) lm.id: lm,
    };

    for (final jointId in exercise.keyJointIds) {
      final lm = byId[jointId];
      if (lm == null) return false;
      if (lm.visibility < 0.5) return false;
      if (lm.x < 0.03 || lm.x > 0.97 || lm.y < 0.03 || lm.y > 0.97) {
        return false;
      }
    }
    return true;
  }

  void _syncFirebaseUser(User? user) {
    _isFirebaseAuthenticated = user != null;
    if (user != null) {
      final displayName = user.displayName?.trim() ?? '';
      final email = user.email?.trim() ?? '';
      _userProfile = _userProfile.copyWith(
        name: displayName.isNotEmpty
            ? displayName
            : (email.isNotEmpty ? email.split('@').first : _userProfile.name),
        email: email.isNotEmpty ? email : _userProfile.email,
      );
      unawaited(_syncFirestoreProfile(user));
    }
  }

  Future<void> _syncFirestoreProfile(User user) async {
    try {
      final synced = await _firestoreService.ensureUserProfile(
        uid: user.uid,
        initialProfile: _userProfile,
      );
      if (synced != null && !_isDisposed) {
        _userProfile = synced;
        _safeNotify();
      }
    } catch (e) {
      debugPrint('Sync profilo Firestore fallito: $e');
    }
  }

  void setLoginMode(bool isLogin) {
    if (_isLoginMode == isLogin) return;
    _isLoginMode = isLogin;
    _authError = null;
    _authMessage = null;
    _safeNotify();
  }

  void clearAuthMessages() {
    if (_authError == null && _authMessage == null) return;
    _authError = null;
    _authMessage = null;
    _safeNotify();
  }

  Future<bool> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (email.trim().isEmpty || password.isEmpty) {
      _authError = 'Inserisci email e password.';
      _authMessage = null;
      _safeNotify();
      return false;
    }

    _isAuthLoading = true;
    _authError = null;
    _authMessage = null;
    _safeNotify();

    try {
      final user = await _authService.signInWithEmail(
        email: email,
        password: password,
      );
      _syncFirebaseUser(user);
      _selectedTabIndex = 0;
      return true;
    } on AuthFailure catch (e) {
      _authError = e.message;
      return false;
    } catch (_) {
      _authError = 'Errore imprevisto durante l\'accesso.';
      return false;
    } finally {
      _isAuthLoading = false;
      _safeNotify();
    }
  }

  Future<bool> signUpWithEmail({
    required String name,
    required String email,
    required String password,
  }) async {
    if (name.trim().isEmpty) {
      _authError = 'Inserisci il tuo nome.';
      _authMessage = null;
      _safeNotify();
      return false;
    }
    if (email.trim().isEmpty || password.length < 6) {
      _authError =
          'Inserisci un\'email valida e una password di almeno 6 caratteri.';
      _authMessage = null;
      _safeNotify();
      return false;
    }

    _isAuthLoading = true;
    _authError = null;
    _authMessage = null;
    _safeNotify();

    try {
      final user = await _authService.signUpWithEmail(
        name: name,
        email: email,
        password: password,
      );
      _syncFirebaseUser(user);
      _selectedTabIndex = 0;
      return true;
    } on AuthFailure catch (e) {
      _authError = e.message;
      return false;
    } catch (_) {
      _authError = 'Errore imprevisto durante la registrazione.';
      return false;
    } finally {
      _isAuthLoading = false;
      _safeNotify();
    }
  }

  Future<bool> signInWithGoogle() async {
    _isAuthLoading = true;
    _authError = null;
    _authMessage = null;
    _safeNotify();

    try {
      final user = await _authService.signInWithGoogle();
      if (user == null) {
        return false;
      }
      _syncFirebaseUser(user);
      _selectedTabIndex = 0;
      return true;
    } on AuthFailure catch (e) {
      _authError = e.message;
      return false;
    } catch (_) {
      _authError = 'Errore imprevisto durante l\'accesso con Google.';
      return false;
    } finally {
      _isAuthLoading = false;
      _safeNotify();
    }
  }

  Future<bool> sendPasswordReset(String email) async {
    if (email.trim().isEmpty) {
      _authError = 'Inserisci prima la tua email per reimpostare la password.';
      _authMessage = null;
      _safeNotify();
      return false;
    }

    _isAuthLoading = true;
    _authError = null;
    _authMessage = null;
    _safeNotify();

    try {
      await _authService.sendPasswordResetEmail(email);
      _authMessage =
          'Email di reimpostazione inviata a ${email.trim()}. Controlla la posta.';
      return true;
    } on AuthFailure catch (e) {
      _authError = e.message;
      return false;
    } catch (_) {
      _authError = 'Impossibile inviare l\'email di recupero.';
      return false;
    } finally {
      _isAuthLoading = false;
      _safeNotify();
    }
  }

  Future<void> signOut() async {
    _isFirebaseAuthenticated = false;
    _authError = null;
    _authMessage = null;
    if (_authService.isAvailable) {
      try {
        await _authService.signOut();
      } catch (_) {}
    }
    _safeNotify();
  }

  void selectTab(int index) {
    if (index == 2) {
      unawaited(signOut());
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

  void updateProfile({String? gender, int? heightCm, int? weightKg}) {
    _userProfile = _userProfile.copyWith(
      gender: gender,
      heightCm: heightCm,
      weightKg: weightKg,
    );
    final uid = _authService.currentUser?.uid;
    if (uid != null && uid.isNotEmpty) {
      unawaited(
        _firestoreService
            .updateUserProfile(uid: uid, profile: _userProfile)
            .catchError(
              (Object e) => debugPrint('Aggiornamento profilo Firestore: $e'),
            ),
      );
    }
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

  /// Avvia o riprende la sessione e invia l'handshake `start` con Firebase JWT al backend.
  Future<void> startSession() async {
    if (!isCameraReady) return;

    try {
      final isFreshStart =
          _sessionRunState == SessionRunState.ended ||
          _sessionRunState == SessionRunState.idle;
      if (isFreshStart) {
        _resetLiveMetrics();
        _sessionId = _generateSessionId();
      }
      _summaryNotification = null;
      _lastSessionSummary = null;
      _resetStreamMetrics();
      _lastFpsTick = DateTime.now();
      _isLocalStreamActive = true;
      _sessionRunState = SessionRunState.running;
      _audioService.playSessionStart();

      if (_webSocketService.isConnected) {
        final token = await _authService.getIdToken();
        final target =
            (_wsUrl.trim().toLowerCase().startsWith('wss://') ||
                    _activeModeUsed?.toUpperCase() == 'CLOUD')
                ? 'cloud'
                : 'edge';
        _webSocketService.sendStartSession(
          exercise: _selectedExercise?.id ?? 'squats',
          token: token,
          target: target,
        );
      }
      _safeNotify();

      await _cameraService.startImageStream(_onCameraFrame);
    } on CameraException catch (e) {
      _isLocalStreamActive = false;
      _sessionRunState = SessionRunState.paused;
      _cameraError = _formatCameraError(e);
      _safeNotify();
    }
  }

  /// Mette in pausa la sessione e invia il comando `pause` al backend.
  Future<void> pauseSession() async {
    if (_isLocalStreamActive) {
      await _cameraService.stopImageStream();
    }
    _isLocalStreamActive = false;
    _localFps = 0;
    _sessionRunState = SessionRunState.paused;
    _clearInFlightFlag();
    if (_webSocketService.isConnected) {
      _webSocketService.sendPauseSession(_sessionId);
    }
    _audioService.playPause();
    _safeNotify();
  }

  /// Avvia o mette in pausa lo stream CameraX (alias retrocompatibile).
  Future<void> toggleLocalStream() async {
    if (_isLocalStreamActive) {
      await pauseSession();
    } else {
      await startSession();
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
    final hadActivity = _liveReps > 0 || _liveErrors > 0;
    _resetLiveMetrics();
    _wsError = null;
    if (_webSocketService.isConnected) {
      _webSocketService.sendReset(_sessionId);
    }
    if (hadActivity) {
      _audioService.playSessionEnd();
    }
    _safeNotify();
  }

  /// Termina la sessione corrente: ferma i frame, invia `stop` con `avg_rtt_ms`,
  /// attende il messaggio `summary` dal backend (timeout 5s) e chiude la WebSocket.
  Future<WsSummaryMessage?> endSession() async {
    if (_isSavingSummary) return _lastSessionSummary;

    if (_isLocalStreamActive) {
      await _cameraService.stopImageStream();
    }
    _isLocalStreamActive = false;
    _localFps = 0;
    _sessionRunState = SessionRunState.ended;
    _clearInFlightFlag();
    _audioService.playSessionEnd();

    if (!_webSocketService.isConnected) {
      _safeNotify();
      return null;
    }

    _isSavingSummary = true;
    _summaryNotification = null;
    _safeNotify();

    final completer = Completer<WsSummaryMessage?>();
    _pendingSummaryCompleter = completer;

    _webSocketService.sendStopSession(avgRttMs: averageRttMs);

    final summary = await completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => null,
    );

    if (identical(_pendingSummaryCompleter, completer)) {
      _pendingSummaryCompleter = null;
    }

    await disconnectWebSocket(notify: false);

    if (summary != null && summary.saved) {
      _lastSummarySaved = true;
      _summaryNotification =
          'Sessione salvata su Cloud (${summary.reps} ripetizioni).';
    } else if (summary != null) {
      _lastSummarySaved = false;
      final detail = summary.detail;
      _summaryNotification = (detail != null && detail.isNotEmpty)
          ? 'Salvataggio su Cloud non riuscito: $detail'
          : 'Sessione terminata ma non salvata su Cloud.';
    } else {
      _lastSummarySaved = false;
      _summaryNotification =
          'Timeout attesa riepilogo dal backend (5s): verifica il salvataggio.';
    }

    _isSavingSummary = false;
    _safeNotify();
    return summary;
  }

  void _handleWsEvent(WsServerEvent event) {
    switch (event) {
      case WsResultEvent(:final result):
        _clearInFlightFlag();
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final rtt = math.max(0, nowMs - result.clientTsMs).toDouble();
        final inFrame = checkBodyInFrame(result, selectedExerciseType);
        _isBodyInFrame = inFrame;
        _framingWarningMessage = inFrame ? null : framingAlertText;
        _lastPoseResult = result;
        _activeModeUsed = result.modeUsed;
        _lastRttMs = rtt;
        _rttSamplesMs.add(rtt);
        _lastInferenceMs = result.inferenceMs;
        _lastNetworkOverheadMs = math.max(0, rtt - result.inferenceMs);
        _lastPayloadBytes = result.payloadBytes;
        final prevReps = _liveReps;
        final prevErrors = _liveErrors;
        _liveReps = result.reps;
        _liveErrors = result.errors;
        _liveState = result.state;
        _liveFeedback = result.feedback;
        _wsError = null;
        if (result.reps > prevReps) {
          _audioService.playRepOk();
        } else if (result.errors > prevErrors) {
          _audioService.playRepError();
        }
        _safeNotify();

      case WsPongEvent(:final pong):
        _activeModeUsed = pong.modeUsed;
        final clientTs = pong.clientTsMs;
        if (clientTs != null) {
          _lastPingRttMs = math
              .max(0, DateTime.now().millisecondsSinceEpoch - clientTs)
              .toDouble();
        }
        _safeNotify();

      case WsResetOkEvent():
        _resetLiveMetrics();
        _wsError = null;
        _safeNotify();

      case WsSessionAckEvent(:final ack):
        _activeModeUsed = ack.modeUsed;
        _safeNotify();

      case WsSummaryEvent(:final summary):
        _lastSessionSummary = summary;
        final pending = _pendingSummaryCompleter;
        if (pending != null && !pending.isCompleted) {
          pending.complete(summary);
        }
        _safeNotify();

      case WsErrorEvent(:final error):
        _clearInFlightFlag();
        _activeModeUsed = error.modeUsed;
        _wsError = '[${error.code}] ${error.message}';
        _safeNotify();

      case WsDisconnectedEvent(:final reason):
        _clearInFlightFlag();
        _activeModeUsed = null;
        final pending = _pendingSummaryCompleter;
        if (pending != null && !pending.isCompleted) {
          pending.complete(null);
        }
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
    _rttSamplesMs.clear();
    _liveReps = 0;
    _liveErrors = 0;
    _liveState = 'IDLE';
    _liveFeedback = '';
    _isBodyInFrame = true;
    _framingWarningMessage = null;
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
    _authSubscription?.cancel();
    _webSocketService.dispose();
    _cameraService.dispose();
    _audioService.dispose();
    super.dispose();
  }
}
