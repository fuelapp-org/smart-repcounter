/// Modello base del profilo utente (dati mockati locali).
class UserProfile {
  const UserProfile({
    required this.name,
    required this.email,
    required this.gender,
    required this.heightCm,
    required this.weightKg,
  });

  final String name;
  final String email;
  final String gender;
  final int heightCm;
  final int weightKg;

  UserProfile copyWith({
    String? name,
    String? email,
    String? gender,
    int? heightCm,
    int? weightKg,
  }) {
    return UserProfile(
      name: name ?? this.name,
      email: email ?? this.email,
      gender: gender ?? this.gender,
      heightCm: heightCm ?? this.heightCm,
      weightKg: weightKg ?? this.weightKg,
    );
  }
}
