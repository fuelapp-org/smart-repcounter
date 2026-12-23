import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../models/workout_session.dart';

/// Modalità del grafico settimanale.
enum ChartMode { volume, accuracy }

/// ViewModel della schermata Stats / Storico.
/// Carica un'intera settimana da Firestore (`users/{uid}/sessions`) con una sola query
/// ordinata per `timestamp` e raggruppa i risultati in Dart (zero indici compositi).
class StatsViewModel extends ChangeNotifier {
  StatsViewModel({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    DateTime? initialDate,
  })  : _customDb = firestore,
        _customAuth = auth {
    final now = _dateOnly(initialDate ?? DateTime.now());
    _selectedDay = now;
    _selectedWeekStart = _startOfWeek(now);
  }

  final FirebaseFirestore? _customDb;
  final FirebaseAuth? _customAuth;
  bool _isDisposed = false;

  late DateTime _selectedWeekStart;
  late DateTime _selectedDay;
  List<WorkoutSession> _weeklySessions = const [];
  Map<int, List<WorkoutSession>> _sessionsByWeekday = const {};
  bool _isLoading = false;
  String? _errorMessage;
  ChartMode _chartMode = ChartMode.volume;

  static const List<String> _monthShortIt = <String>[
    'Gen',
    'Feb',
    'Mar',
    'Apr',
    'Mag',
    'Giu',
    'Lug',
    'Ago',
    'Set',
    'Ott',
    'Nov',
    'Dic',
  ];

  static const List<String> weekdayLabels = <String>[
    'Lun',
    'Mar',
    'Mer',
    'Gio',
    'Ven',
    'Sab',
    'Dom',
  ];

  // Getters
  DateTime get selectedWeekStart => _selectedWeekStart;
  DateTime get selectedDay => _selectedDay;
  List<WorkoutSession> get weeklySessions => _weeklySessions;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  ChartMode get chartMode => _chartMode;

  bool get canGoNextWeek {
    final currentWeekStart = _startOfWeek(DateTime.now());
    return _selectedWeekStart.isBefore(currentWeekStart);
  }

  /// Date della settimana selezionata (7 elementi, da lunedì a domenica).
  List<DateTime> get weekDays => List<DateTime>.generate(
        7,
        (i) => _selectedWeekStart.add(Duration(days: i)),
        growable: false,
      );

  /// Etichetta range della settimana (es. `21 - 27 Dic` oppure `28 Dic - 3 Gen`).
  String get weekRangeLabel {
    final start = _selectedWeekStart;
    final end = start.add(const Duration(days: 6));
    final startMonth = _monthShortIt[start.month - 1];
    final endMonth = _monthShortIt[end.month - 1];
    if (start.month == end.month) {
      return '${start.day} - ${end.day} $endMonth';
    }
    return '${start.day} $startMonth - ${end.day} $endMonth';
  }

  // --- KPI settimanali ---

  int get totalReps => _weeklySessions.fold<int>(0, (acc, s) => acc + s.reps);

  int get totalCleanReps =>
      _weeklySessions.fold<int>(0, (acc, s) => acc + s.cleanReps);

  int get totalErrors =>
      _weeklySessions.fold<int>(0, (acc, s) => acc + s.errors);

  int get totalSessions => _weeklySessions.length;

  int get activeDaysCount => _sessionsByWeekday.length;

  /// Form accuracy media ponderata sul numero totale di ripetizioni della settimana.
  double get weeklyFormAccuracy {
    if (totalReps <= 0) return 0.0;
    return (totalCleanReps / totalReps) * 100.0;
  }

  // --- Aggregazioni giornaliere (weekday 1 = Lun .. 7 = Dom) ---

  List<WorkoutSession> sessionsForWeekday(int weekday) {
    return _sessionsByWeekday[weekday] ?? const [];
  }

  List<WorkoutSession> get selectedDaySessions {
    return sessionsForWeekday(_selectedDay.weekday);
  }

  int dailyCleanReps(int weekday) {
    return sessionsForWeekday(weekday)
        .fold<int>(0, (acc, s) => acc + s.cleanReps);
  }

  int dailyErrors(int weekday) {
    return sessionsForWeekday(weekday).fold<int>(0, (acc, s) => acc + s.errors);
  }

  int dailyTotalReps(int weekday) {
    return sessionsForWeekday(weekday).fold<int>(0, (acc, s) => acc + s.reps);
  }

  /// Form accuracy media ponderata di un singolo giorno (`null` se nessuna sessione).
  double? dailyFormAccuracy(int weekday) {
    final sessions = sessionsForWeekday(weekday);
    if (sessions.isEmpty) return null;
    final reps = sessions.fold<int>(0, (acc, s) => acc + s.reps);
    if (reps <= 0) {
      final errors = sessions.fold<int>(0, (acc, s) => acc + s.errors);
      return errors == 0 ? 100.0 : 0.0;
    }
    final clean = sessions.fold<int>(0, (acc, s) => acc + s.cleanReps);
    return (clean / reps) * 100.0;
  }

  // --- Azioni UI ---

  void setChartMode(ChartMode mode) {
    if (_chartMode == mode) return;
    _chartMode = mode;
    _safeNotify();
  }

  void selectDay(DateTime day) {
    final target = _dateOnly(day);
    if (target == _selectedDay) return;
    _selectedDay = target;
    _safeNotify();
  }

  Future<void> previousWeek() async {
    _selectedWeekStart = _selectedWeekStart.subtract(const Duration(days: 7));
    _selectedDay = _selectedWeekStart;
    await loadCurrentWeek();
  }

  Future<void> nextWeek() async {
    if (!canGoNextWeek) return;
    _selectedWeekStart = _selectedWeekStart.add(const Duration(days: 7));
    final today = _dateOnly(DateTime.now());
    final weekEnd = _selectedWeekStart.add(const Duration(days: 6));
    _selectedDay =
        (!today.isBefore(_selectedWeekStart) && !today.isAfter(weekEnd))
            ? today
            : _selectedWeekStart;
    await loadCurrentWeek();
  }

  Future<void> refresh() => loadCurrentWeek();

  /// Esegue una sola query Firestore per tutta la settimana selezionata.
  Future<void> loadCurrentWeek() async {
    final db = _customDb ?? (Firebase.apps.isNotEmpty ? FirebaseFirestore.instance : null);
    final auth = _customAuth ?? (Firebase.apps.isNotEmpty ? FirebaseAuth.instance : null);
    final uid = auth?.currentUser?.uid;

    if (db == null || uid == null || uid.isEmpty) {
      _weeklySessions = const [];
      _sessionsByWeekday = const {};
      _errorMessage = null;
      _isLoading = false;
      _safeNotify();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final weekEnd = _selectedWeekStart.add(const Duration(days: 7));
      final snapshot = await db
          .collection('users')
          .doc(uid)
          .collection('sessions')
          .where(
            'timestamp',
            isGreaterThanOrEqualTo: Timestamp.fromDate(_selectedWeekStart),
          )
          .where('timestamp', isLessThan: Timestamp.fromDate(weekEnd))
          .orderBy('timestamp', descending: true)
          .get();

      final sessions = snapshot.docs
          .map(WorkoutSession.fromFirestore)
          .toList(growable: false);

      final grouped = <int, List<WorkoutSession>>{};
      for (final s in sessions) {
        final weekday = s.timestamp.weekday; // 1 = Lun .. 7 = Dom
        grouped.putIfAbsent(weekday, () => <WorkoutSession>[]).add(s);
      }

      _weeklySessions = sessions;
      _sessionsByWeekday = grouped;
      _errorMessage = null;
    } catch (e) {
      _errorMessage = 'Impossibile caricare le statistiche: $e';
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Restituisce il lunedì alle 00:00:00 della settimana contenente [d].
  static DateTime _startOfWeek(DateTime d) {
    final clean = _dateOnly(d);
    return clean.subtract(Duration(days: clean.weekday - DateTime.monday));
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
