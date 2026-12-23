/// Costanti globali dell'app (endpoint Edge/Cloud, limiti frame, timeout).
class AppConstants {
  AppConstants._();

  /// URL WebSocket di default per il nodo Edge locale visto dall'emulatore Android.
  /// Su dispositivo fisico usa `ws://<IP_PC>:8080/ws/analyze`.
  /// Su Google Cloud Run usa `wss://<SERVICE_URL>/ws/analyze`.
  static const String defaultEdgeWsUrl = 'ws://172.20.10.2:8080/ws/analyze';

  /// Modalità richiesta di default (`EDGE`, `CLOUD` o `AUTO`).
  static const String defaultMode = 'AUTO';

  /// Risoluzione massima del frame inviato in WebSocket (480x640 portrait).
  static const int maxFrameWidth = 480;
  static const int maxFrameHeight = 640;

  /// Lato lungo massimo del frame inviato al backend (allineato a docs/protocol.md).
  static const int maxFrameLongSide = 640;

  /// Qualità compressione JPEG (70–75% per ridurre payload e RTT).
  static const int jpegQuality = 72;

  /// Timeout per connessione iniziale e singola richiesta frame.
  static const Duration wsConnectTimeout = Duration(seconds: 5);
  static const Duration wsRequestTimeout = Duration(seconds: 6);

  /// Normalizza un URL backend verso `ws(s)://host:port/ws/analyze`.
  static Uri normalizeWsUri(String rawUrl) {
    final trimmed = rawUrl.trim();
    final parsed = Uri.parse(trimmed);
    final scheme = switch (parsed.scheme.toLowerCase()) {
      'http' => 'ws',
      'https' => 'wss',
      'ws' => 'ws',
      'wss' => 'wss',
      _ => parsed.scheme,
    };
    final path = (parsed.path.isEmpty || parsed.path == '/')
        ? '/ws/analyze'
        : parsed.path;
    return parsed.replace(scheme: scheme, path: path);
  }

  /// Ricava l'URL HTTP `/health` corrispondente a un URL WebSocket `/ws/analyze`.
  static Uri healthUriFromWsUrl(String wsUrl) {
    final uri = normalizeWsUri(wsUrl);
    final httpScheme = uri.scheme == 'wss' ? 'https' : 'http';
    return uri.replace(
      scheme: httpScheme,
      path: '/health',
      query: null,
      fragment: null,
    );
  }
}
