import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/pose_result.dart';
import '../utils/constants.dart';

/// Servizio WebSocket/HTTP allineato a `docs/protocol.md` (backend v1).
class WebSocketService {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final _eventsController = StreamController<WsServerEvent>.broadcast();

  bool _isConnected = false;
  bool get isConnected => _isConnected;

  Stream<WsServerEvent> get events => _eventsController.stream;

  /// Verifica `GET /health` sul nodo Edge/Cloud derivato dall'URL WebSocket.
  Future<Map<String, dynamic>> checkHealth(String wsUrl) async {
    final healthUri = AppConstants.healthUriFromWsUrl(wsUrl);
    final response = await http
        .get(healthUri)
        .timeout(AppConstants.wsConnectTimeout);
    if (response.statusCode != 200) {
      throw Exception('Healthcheck fallito (HTTP ${response.statusCode}).');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Apre la connessione WebSocket verso `/ws/analyze`.
  /// Usa `dart:io` `WebSocket.connect` con timeout esplicito per evitare
  /// blocchi su `sink.close()` quando l'handshake fallisce o va in timeout.
  Future<void> connect(String wsUrl) async {
    await disconnect();

    final uri = AppConstants.normalizeWsUri(wsUrl);
    if (uri.scheme != 'ws' && uri.scheme != 'wss') {
      throw ArgumentError('URL WebSocket non valido: usa ws:// o wss://.');
    }

    final socket = await WebSocket.connect(uri.toString()).timeout(
      AppConstants.wsConnectTimeout,
      onTimeout: () => throw TimeoutException(
        'Timeout connessione WebSocket verso $uri '
        '(${AppConstants.wsConnectTimeout.inSeconds}s).',
      ),
    );
    socket.pingInterval = const Duration(seconds: 15);

    final channel = IOWebSocketChannel(socket);
    _channel = channel;
    _isConnected = true;

    _subscription = channel.stream.listen(
      _handleIncomingMessage,
      onError: (Object error) {
        _isConnected = false;
        if (!_eventsController.isClosed) {
          _eventsController.add(WsDisconnectedEvent(error.toString()));
        }
      },
      onDone: () {
        _isConnected = false;
        if (!_eventsController.isClosed) {
          _eventsController.add(const WsDisconnectedEvent());
        }
      },
      cancelOnError: false,
    );
  }

  void _handleIncomingMessage(dynamic raw) {
    if (raw is! String || _eventsController.isClosed) return;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final type = (decoded['type'] as String?)?.toLowerCase();
      switch (type) {
        case 'result':
          _eventsController.add(WsResultEvent(PoseResult.fromJson(decoded)));
        case 'pong':
          _eventsController.add(WsPongEvent(WsPongMessage.fromJson(decoded)));
        case 'reset_ok':
          _eventsController.add(
            WsResetOkEvent((decoded['session_id'] as String?) ?? ''),
          );
        case 'session_ack':
          _eventsController.add(
            WsSessionAckEvent(WsSessionAckMessage.fromJson(decoded)),
          );
        case 'summary':
          _eventsController.add(
            WsSummaryEvent(WsSummaryMessage.fromJson(decoded)),
          );
        case 'error':
          _eventsController.add(WsErrorEvent(WsErrorMessage.fromJson(decoded)));
        default:
          break;
      }
    } catch (e) {
      _eventsController.add(
        WsErrorEvent(
          WsErrorMessage(
            code: 'client_parse_error',
            message: 'Risposta server non leggibile: $e',
            modeUsed: 'EDGE',
          ),
        ),
      );
    }
  }

  /// Invia un frame JPEG codificato in Base64 secondo il contratto `frame`.
  void sendFrame({
    required String sessionId,
    required String userId,
    required String exercise,
    required int frameId,
    required int timestampMs,
    required String imageB64,
    String mode = AppConstants.defaultMode,
    String format = 'jpeg',
    int rotationDeg = 0,
    bool isMirrored = false,
  }) {
    _sendJson({
      'type': 'frame',
      'session_id': sessionId,
      'user_id': userId,
      'exercise': exercise,
      'frame_id': frameId,
      'timestamp_ms': timestampMs,
      'mode': mode,
      'format': format,
      'rotation_deg': rotationDeg,
      'is_mirrored': isMirrored,
      'image_b64': imageB64,
    });
  }

  /// Invia un `ping` per misurare l'RTT puro di rete.
  void sendPing({int? timestampMs}) {
    _sendJson({
      'type': 'ping',
      'timestamp_ms': timestampMs ?? DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Azzera lo stato FSM e lo smoothing lato backend per la sessione corrente.
  void sendReset(String sessionId) {
    _sendJson({'type': 'reset', 'session_id': sessionId});
  }

  /// Invia l'handshake iniziale di avvio sessione con JWT Firebase e target (`edge` / `cloud`).
  void sendStartSession({
    required String exercise,
    required String? token,
    required String target,
  }) {
    _sendJson({
      'action': 'start',
      'exercise': exercise,
      'token': token ?? '',
      'target': target,
    });
  }

  /// Segnala al backend che la sessione è in pausa.
  void sendPauseSession(String sessionId, {int? timestampMs}) {
    _sendJson({
      'action': 'pause',
      'type': 'pause',
      'session_id': sessionId,
      'timestamp_ms': timestampMs ?? DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Invia il segnale di chiusura `stop` con `avg_rtt_ms` per il salvataggio Edge → Cloud.
  void sendStopSession({required double avgRttMs}) {
    _sendJson({
      'action': 'stop',
      'avg_rtt_ms': double.parse(avgRttMs.toStringAsFixed(2)),
    });
  }

  void _sendJson(Map<String, dynamic> payload) {
    final channel = _channel;
    if (!_isConnected || channel == null) return;
    channel.sink.add(jsonEncode(payload));
  }

  /// Chiude la connessione WebSocket senza bloccarsi e senza chiudere lo stream eventi.
  Future<void> disconnect() async {
    _isConnected = false;
    final sub = _subscription;
    _subscription = null;
    await sub?.cancel();

    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await channel.sink.close().timeout(const Duration(seconds: 1));
      } catch (_) {
        // Ignora eventuali timeout o errori in chiusura.
      }
    }
  }

  Future<void> dispose() async {
    await disconnect();
    await _eventsController.close();
  }
}
