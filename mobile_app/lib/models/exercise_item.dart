/// Modello base di un esercizio selezionabile nell'app.
class ExerciseItem {
  const ExerciseItem({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.muscleGroup,
  });

  final String id;
  final String name;
  final String subtitle;
  final String muscleGroup;
}
