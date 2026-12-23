import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';

import '../models/user_profile.dart';

/// Servizio Cloud Firestore per il flusso diretto Mobile ↔ Cloud (`users/{uid}`).
class FirestoreService {
  FirestoreService({FirebaseFirestore? firestore}) : _customDb = firestore;

  final FirebaseFirestore? _customDb;

  bool get isAvailable => _customDb != null || Firebase.apps.isNotEmpty;

  FirebaseFirestore get _db => _customDb ?? FirebaseFirestore.instance;

  DocumentReference<Map<String, dynamic>> _userDoc(String uid) {
    return _db.collection('users').doc(uid);
  }

  /// Crea `users/{uid}` se non esiste; altrimenti restituisce il profilo salvato.
  Future<UserProfile?> ensureUserProfile({
    required String uid,
    required UserProfile initialProfile,
  }) async {
    if (!isAvailable || uid.isEmpty) return null;
    final docRef = _userDoc(uid);
    final snapshot = await docRef.get();
    final data = snapshot.data();

    if (!snapshot.exists || data == null) {
      final createdAt = initialProfile.createdAt ?? DateTime.now().toIso8601String();
      final toSave = initialProfile.copyWith(createdAt: createdAt);
      await docRef.set(toSave.toFirestoreMap());
      return toSave;
    }

    return UserProfile.fromFirestore(
      data,
      email: initialProfile.email,
      fallback: initialProfile,
    );
  }

  /// Aggiorna i campi profilo su `users/{uid}` senza sovrascrivere `created_at`.
  Future<void> updateUserProfile({
    required String uid,
    required UserProfile profile,
  }) async {
    if (!isAvailable || uid.isEmpty) return;
    await _userDoc(uid).set(
      profile.toFirestoreUpdateMap(),
      SetOptions(merge: true),
    );
  }
}
