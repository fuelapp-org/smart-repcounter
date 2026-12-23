import 'package:cloud_firestore/cloud_firestore.dart';

/// Attività giornaliera per riepiloghi rapidi.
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

/// Modello di una sessione di allenamento salvata in `users/{uid}/sessions/{sessionId}`.
class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.exercise,
    required this.reps,
    required this.timestamp,
    this.errors = 0,
    this.errorBreakdown = const <String, int>{},
    this.durationSec = 0,
    this.target = 'edge',
    this.avgInferenceMs,
    this.avgRttMs,
  });

  final String id;
  final String exercise;
  final int reps;
  final int errors;
  final Map<String, int> errorBreakdown;
  final int durationSec;
  final String target;
  final double? avgInferenceMs;
  final double? avgRttMs;
  final DateTime timestamp;

  /// Alias compatibile con il codice esistente.
  String get exerciseId => exercise;

  /// Ripetizioni eseguite senza errori tecnici.
  int get cleanReps => (reps - errors).clamp(0, reps);

  /// Accuratezza tecnica percentuale [0.0, 100.0].
  double get formAccuracy {
    if (reps <= 0) {
      return errors == 0 ? 100.0 : 0.0;
    }
    return (cleanReps / reps) * 100.0;
  }

  /// Durata formattata `mm:ss`.
  String get formattedDuration {
    final safe = durationSec < 0 ? 0 : durationSec;
    final mins = (safe ~/ 60).toString().padLeft(2, '0');
    final secs = (safe % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  /// Nome leggibile dell'esercizio in italiano.
  String get displayName => switch (exercise.trim().toLowerCase()) {
        'squats' || 'squat' => 'Squat',
        'push_ups' || 'push_up' || 'pushups' => 'Piegamenti',
        'pull_ups' || 'pull_up' || 'pullups' => 'Trazioni',
        'curls' || 'curl' || 'bicep_curl' => 'Curl',
        final other => other.isEmpty ? 'Esercizio' : other,
      };

  /// Normalizza l'ID esercizio per le icone personalizzate `ExerciseIcon`.
  String get normalizedExerciseId => switch (exercise.trim().toLowerCase()) {
        'squats' || 'squat' => 'squats',
        'push_ups' || 'push_up' || 'pushups' => 'push_ups',
        'pull_ups' || 'pull_up' || 'pullups' => 'pull_ups',
        'curls' || 'curl' || 'bicep_curl' => 'curls',
        final other => other,
      };

  bool get isCloud => target.trim().toLowerCase() == 'cloud';

  factory WorkoutSession.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};

    final rawBreakdown = data['error_breakdown'];
    final parsedBreakdown = <String, int>{};
    if (rawBreakdown is Map) {
      for (final entry in rawBreakdown.entries) {
        final v = entry.value;
        if (v is num && v > 0) {
          parsedBreakdown[entry.key.toString()] = v.toInt();
        }
      }
    }

    final rawTimestamp = data['timestamp'];
    DateTime parsedTime;
    if (rawTimestamp is Timestamp) {
      parsedTime = rawTimestamp.toDate();
    } else if (rawTimestamp is DateTime) {
      parsedTime = rawTimestamp;
    } else if (rawTimestamp is String) {
      parsedTime = DateTime.tryParse(rawTimestamp) ?? DateTime.now();
    } else {
      parsedTime = DateTime.now();
    }

    return WorkoutSession(
      id: doc.id,
      exercise: (data['exercise'] as String?) ?? 'squats',
      reps: ((data['reps'] as num?) ?? 0).toInt(),
      errors: ((data['errors'] as num?) ?? 0).toInt(),
      errorBreakdown: parsedBreakdown,
      durationSec: ((data['duration_sec'] as num?) ?? 0).toInt(),
      target: (data['target'] as String?) ?? 'edge',
      avgInferenceMs: (data['avg_inference_ms'] as num?)?.toDouble(),
      avgRttMs: (data['avg_rtt_ms'] as num?)?.toDouble(),
      timestamp: parsedTime,
    );
  }
}
