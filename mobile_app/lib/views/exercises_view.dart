import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/exercise_item.dart';
import '../viewmodels/workout_viewmodel.dart';
import 'camera_view.dart';

/// Schermata di selezione rapida degli esercizi principali.
class ExercisesView extends StatelessWidget {
  const ExercisesView({super.key});

  IconData _iconForExercise(String id) {
    return switch (id) {
      'pull_ups' => Icons.accessibility_new,
      'push_ups' => Icons.sports_gymnastics,
      'squats' => Icons.directions_run,
      'curls' => Icons.fitness_center,
      _ => Icons.fitness_center,
    };
  }

  void _openExercise(BuildContext context, ExerciseItem exercise) {
    context.read<WorkoutViewModel>().selectExercise(exercise);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const CameraView(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Scegli un esercizio',
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          'Seleziona l\'attività per aprire l\'anteprima fotocamera (mockup).',
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        ...vm.exercises.map(
          (exercise) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                leading: CircleAvatar(
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.onPrimaryContainer,
                  child: Icon(_iconForExercise(exercise.id)),
                ),
                title: Text(
                  exercise.name,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(exercise.subtitle),
                      const SizedBox(height: 2),
                      Text(
                        exercise.muscleGroup,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openExercise(context, exercise),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
