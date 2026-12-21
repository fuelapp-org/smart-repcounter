import 'package:flutter/foundation.dart';

import '../models/exercise_item.dart';
import '../models/user_profile.dart';
import '../models/workout_session.dart';

/// ViewModel principale: gestisce stato demo auth, esercizi, profilo e stats mock.
class WorkoutViewModel extends ChangeNotifier {
  bool _isDemoAuth = false;
  bool _isLoginMode = true;
  int _selectedTabIndex = 0;
  ExerciseItem? _selectedExercise;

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

  void setLoginMode(bool isLogin) {
    if (_isLoginMode == isLogin) return;
    _isLoginMode = isLogin;
    notifyListeners();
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
    notifyListeners();
  }

  void exitDemoMode() {
    _isDemoAuth = false;
    notifyListeners();
  }

  void selectTab(int index) {
    if (index == 2) {
      exitDemoMode();
      return;
    }
    if (_selectedTabIndex == index) return;
    _selectedTabIndex = index;
    notifyListeners();
  }

  void selectExercise(ExerciseItem exercise) {
    _selectedExercise = exercise;
    notifyListeners();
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
    notifyListeners();
  }
}
