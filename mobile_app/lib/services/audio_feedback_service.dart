import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// Servizio leggero per il feedback sonoro (rep corretta, errore, pausa, fine sessione).
class AudioFeedbackService {
  AudioFeedbackService({AudioPlayer? player}) : _customPlayer = player;

  final AudioPlayer? _customPlayer;
  AudioPlayer? _player;
  bool _isMuted = false;
  bool _isDisposed = false;

  bool get isMuted => _isMuted;

  void setMuted(bool muted) {
    _isMuted = muted;
  }

  void toggleMute() {
    _isMuted = !_isMuted;
  }

  AudioPlayer _ensurePlayer() {
    if (_player != null) return _player!;
    final p = _customPlayer ?? AudioPlayer();
    p.setReleaseMode(ReleaseMode.stop);
    _player = p;
    return p;
  }

  Future<void> _playAsset(String fileName) async {
    if (_isMuted || _isDisposed) return;
    try {
      final player = _ensurePlayer();
      await player.stop();
      await player.play(AssetSource('sounds/$fileName'));
    } catch (_) {
      // Ignora errori audio in ambienti headless, test o piattaforme senza driver audio.
    }
  }

  /// Suono ascendente breve quando si avvia o riprende la sessione.
  void playSessionStart() => unawaited(_playAsset('start.wav'));

  /// Suono breve per ripetizione corretta completata.
  void playRepOk() => unawaited(_playAsset('rep_ok.wav'));

  /// Suono grave doppio per errore di postura/tecnica.
  void playRepError() => unawaited(_playAsset('rep_error.wav'));

  /// Suono discendente morbido quando si mette in pausa / ferma acquisizione.
  void playPause() => unawaited(_playAsset('pause.wav'));

  /// Accordo breve quando si termina la sessione.
  void playSessionEnd() => unawaited(_playAsset('session_end.wav'));

  Future<void> dispose() async {
    _isDisposed = true;
    final p = _player;
    _player = null;
    if (p != null) {
      try {
        await p.dispose();
      } catch (_) {}
    }
  }
}
