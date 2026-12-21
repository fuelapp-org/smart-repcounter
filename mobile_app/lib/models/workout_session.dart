/// Attività giornaliera mockata per la schermata statistiche.
class DailyActivity {
  const DailyActivity({
    required this.dayLabel,
    required this.reps,
  });

  final String dayLabel;
  final int reps;
}

/// Riepilogo statistico dell'attività utente.
class WorkoutStats {
  const WorkoutStats({
    required this.daysUsed,
    required this.totalSessions,
    required this.totalReps,
    required this.weeklyActivity,
  });

  final int daysUsed;
  final int totalSessions;
  final int totalReps;
  final List<DailyActivity> weeklyActivity;

  int get maxDailyReps => weeklyActivity.fold<int>(
        1,
        (max, item) => item.reps > max ? item.reps : max,
      );
}

/// Modello che rappresenta una sessione di allenamento.
class WorkoutSession {
  const WorkoutSession({
    required this.exerciseId,
    required this.reps,
    required this.timestamp,
  });

  final String exerciseId;
  final int reps;
  final DateTime timestamp;
}
