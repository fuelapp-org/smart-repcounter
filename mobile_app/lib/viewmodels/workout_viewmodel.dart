import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../models/exercise_item.dart';
import '../models/user_profile.dart';
import '../models/workout_session.dart';
import '../services/camera_service.dart';

/// ViewModel principale: gestisce stato demo auth, esercizi, profilo, stats e CameraX locale.
class WorkoutViewModel extends ChangeNotifier {
  WorkoutViewModel({CameraService? cameraService})
      : _cameraService = cameraService ?? CameraService();

  final CameraService _cameraService;
  bool _isDisposed = false;

  bool _isDemoAuth = false;
  bool _isLoginMode = true;
  int _selectedTabIndex = 0;
  ExerciseItem? _selectedExercise;

  bool _isCameraLoading = false;
  bool _isLocalStreamActive = false;
  String? _cameraError;
  int _localFrameCount = 0;
  int _framesSinceLastFpsTick = 0;
  DateTime? _lastFpsTick;
  double _localFps = 0;
  String? _lastFrameResolution;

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

  bool get isDemoAuth => _isDemoAuth;
  bool get isLoginMode => _isLoginMode;
  int get selectedTabIndex => _selectedTabIndex;
  List<ExerciseItem> get exercises => List.unmodifiable(_exercises);
  ExerciseItem? get selectedExercise => _selectedExercise;
  UserProfile get userProfile => _userProfile;
  WorkoutStats get stats => _stats;

  CameraController? get cameraController => _cameraService.controller;
  bool get isCameraLoading => _isCameraLoading;
  bool get isCameraReady => _cameraService.isInitialized && !_isCameraLoading;
  bool get isLocalStreamActive => _isLocalStreamActive;
  bool get canSwitchCamera => _cameraService.canSwitchCamera;
  String? get cameraError => _cameraError;
  int get localFrameCount => _localFrameCount;
  double get localFps => _localFps;
  String? get lastFrameResolution => _lastFrameResolution;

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
    _selectedExercise = exercise;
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

  /// Avvia o ferma lo stream locale dei frame CameraX senza aprire WebSocket.
  Future<void> toggleLocalStream() async {
    if (!isCameraReady) return;

    try {
      if (_isLocalStreamActive) {
        await _cameraService.stopImageStream();
        _isLocalStreamActive = false;
        _localFps = 0;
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
      return;
    }

    final elapsedMs = now.difference(lastTick).inMilliseconds;
    if (elapsedMs >= 1000) {
      _localFps = (_framesSinceLastFpsTick * 1000) / elapsedMs;
      _framesSinceLastFpsTick = 0;
      _lastFpsTick = now;
      _lastFrameResolution = '${image.width}x${image.height}';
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
    _cameraService.dispose();
    super.dispose();
  }
}
