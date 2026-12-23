/// Modello profilo utente sincronizzato con Cloud Firestore (`users/{uid}`).
class UserProfile {
  const UserProfile({
    required this.name,
    required this.email,
    required this.gender,
    required this.heightCm,
    required this.weightKg,
    this.createdAt,
  });

  final String name;
  final String email;
  final String gender;
  final int heightCm;
  final int weightKg;
  final String? createdAt;

  /// Mappa JSON per il documento Firestore `users/{uid}`.
  Map<String, dynamic> toFirestoreMap() {
    return {
      'name': name,
      'gender': gender,
      'height_cm': heightCm,
      'weight_kg': weightKg,
      'created_at': createdAt ?? DateTime.now().toIso8601String(),
    };
  }

  /// Mappa per aggiornamenti parziali senza sovrascrivere `created_at`.
  Map<String, dynamic> toFirestoreUpdateMap() {
    return {
      'name': name,
      'gender': gender,
      'height_cm': heightCm,
      'weight_kg': weightKg,
    };
  }

  factory UserProfile.fromFirestore(
    Map<String, dynamic> data, {
    required String email,
    required UserProfile fallback,
  }) {
    return UserProfile(
      name: (data['name'] as String?)?.trim().isNotEmpty == true
          ? (data['name'] as String).trim()
          : fallback.name,
      email: email.isNotEmpty ? email : fallback.email,
      gender: (data['gender'] as String?)?.trim().isNotEmpty == true
          ? (data['gender'] as String).trim()
          : fallback.gender,
      heightCm: (data['height_cm'] as num?)?.toInt() ?? fallback.heightCm,
      weightKg: (data['weight_kg'] as num?)?.toInt() ?? fallback.weightKg,
      createdAt: data['created_at'] as String?,
    );
  }

  UserProfile copyWith({
    String? name,
    String? email,
    String? gender,
    int? heightCm,
    int? weightKg,
    String? createdAt,
  }) {
    return UserProfile(
      name: name ?? this.name,
      email: email ?? this.email,
      gender: gender ?? this.gender,
      heightCm: heightCm ?? this.heightCm,
      weightKg: weightKg ?? this.weightKg,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
