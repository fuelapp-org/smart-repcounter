import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Eccezione leggera con messaggio già pronto in italiano per la UI.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Wrapper di Firebase Auth (Email/Password + Google Sign-In)
/// per il flusso diretto Mobile ↔ Cloud (architettura 3-Tier).
class AuthService {
  AuthService({
    FirebaseAuth? firebaseAuth,
    GoogleSignIn? googleSignIn,
  })  : _customAuth = firebaseAuth,
        _customGoogleSignIn = googleSignIn;

  final FirebaseAuth? _customAuth;
  final GoogleSignIn? _customGoogleSignIn;
  bool _googleInitialized = false;

  bool get isAvailable => _customAuth != null || Firebase.apps.isNotEmpty;

  FirebaseAuth get _auth {
    if (_customAuth != null) return _customAuth;
    if (Firebase.apps.isEmpty) {
      throw const AuthFailure('Firebase Auth non inizializzato.');
    }
    return FirebaseAuth.instance;
  }

  GoogleSignIn get _googleSignIn =>
      _customGoogleSignIn ?? GoogleSignIn.instance;

  Future<void> _ensureGoogleInitialized() async {
    if (_googleInitialized) return;
    await _googleSignIn.initialize();
    _googleInitialized = true;
  }

  User? get currentUser {
    if (!isAvailable) return null;
    return _auth.currentUser;
  }

  /// Restituisce il Firebase ID Token (JWT) dell'utente autenticato.
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (!isAvailable) return null;
    try {
      return await _auth.currentUser?.getIdToken(forceRefresh);
    } catch (_) {
      return null;
    }
  }

  Stream<User?> authStateChanges() {
    if (!isAvailable) return const Stream<User?>.empty();
    return _auth.authStateChanges();
  }

  Future<User> signInWithEmail({
    required String email,
    required String password,
  }) async {
    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = cred.user;
      if (user == null) {
        throw const AuthFailure('Impossibile recuperare il profilo utente.');
      }
      return user;
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_mapFirebaseError(e));
    }
  }

  Future<User> signUpWithEmail({
    required String name,
    required String email,
    required String password,
  }) async {
    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = cred.user;
      if (user == null) {
        throw const AuthFailure('Registrazione riuscita ma utente non trovato.');
      }
      final trimmedName = name.trim();
      if (trimmedName.isNotEmpty) {
        await user.updateDisplayName(trimmedName);
        await user.reload();
      }
      return _auth.currentUser ?? user;
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_mapFirebaseError(e));
    }
  }

  /// Accesso tramite Google Sign-In. Restituisce `null` se l'utente annulla.
  Future<User?> signInWithGoogle() async {
    try {
      await _ensureGoogleInitialized();
      final account = await _googleSignIn.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const AuthFailure(
          'Token Google mancante: verifica la configurazione SHA-1 in Firebase.',
        );
      }
      final credential = GoogleAuthProvider.credential(idToken: idToken);
      final cred = await _auth.signInWithCredential(credential);
      return cred.user;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return null;
      }
      throw AuthFailure(
        e.description ?? 'Errore durante l\'accesso con Google (${e.code.name}).',
      );
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_mapFirebaseError(e));
    }
  }

  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_mapFirebaseError(e));
    }
  }

  Future<void> signOut() async {
    if (_googleInitialized) {
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
    }
    if (!isAvailable) return;
    await _auth.signOut();
  }

  String _mapFirebaseError(FirebaseAuthException e) {
    return switch (e.code) {
      'invalid-email' => 'Indirizzo email non valido.',
      'user-disabled' => 'Questo account è stato disabilitato.',
      'user-not-found' => 'Nessun account trovato con questa email.',
      'wrong-password' || 'invalid-credential' =>
        'Email o password non corretti.',
      'email-already-in-use' =>
        'Esiste già un account registrato con questa email.',
      'weak-password' =>
        'Password troppo debole (usa almeno 6 caratteri).',
      'too-many-requests' =>
        'Troppi tentativi ravvicinati. Riprova tra qualche minuto.',
      'network-request-failed' =>
        'Errore di rete: controlla la connessione Internet.',
      'account-exists-with-different-credential' =>
        'Questa email è già associata a un altro metodo di accesso.',
      'operation-not-allowed' =>
        'Metodo di accesso non abilitato in Firebase Console → Authentication.',
      _ => e.message ?? 'Errore autenticazione (${e.code}).',
    };
  }
}
