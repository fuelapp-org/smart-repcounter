/// Singolo landmark MediaPipe Pose in coordinate normalizzate [0.0, 1.0].
class PoseLandmark {
  const PoseLandmark({
    required this.id,
    required this.x,
    required this.y,
    required this.z,
    required this.visibility,
  });

  final int id;
  final double x;
  final double y;
  final double z;
  final double visibility;

  factory PoseLandmark.fromJson(Map<String, dynamic> json) {
    return PoseLandmark(
      id: (json['id'] as num).toInt(),
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      z: ((json['z'] as num?) ?? 0).toDouble(),
      visibility: (json['visibility'] as num).toDouble(),
    );
  }
}

/// Segmento scheletro da evidenziare nell'overlay (`info`, `warning`, `error`).
class HighlightSegment {
  const HighlightSegment({
    required this.startIdx,
    required this.endIdx,
    required this.severity,
    required this.label,
  });

  final int startIdx;
  final int endIdx;
  final String severity;
  final String label;

  factory HighlightSegment.fromJson(Map<String, dynamic> json) {
    return HighlightSegment(
      startIdx: (json['start_idx'] as num).toInt(),
      endIdx: (json['end_idx'] as num).toInt(),
      severity: (json['severity'] as String?) ?? 'info',
      label: (json['label'] as String?) ?? '',
    );
  }
}

/// Risultato di analisi postura ricevuto dal backend (`type == "result"`).
class PoseResult {
  const PoseResult({
    required this.sessionId,
    required this.frameId,
    required this.modeUsed,
    required this.clientTsMs,
    required this.inferenceMs,
    required this.payloadBytes,
    required this.poseDetected,
    required this.landmarks,
    required this.highlightSegments,
    required this.reps,
    required this.errors,
    required this.state,
    required this.feedback,
  });

  final String sessionId;
  final int frameId;
  final String modeUsed;
  final int clientTsMs;
  final double inferenceMs;
  final int payloadBytes;
  final bool poseDetected;
  final List<PoseLandmark> landmarks;
  final List<HighlightSegment> highlightSegments;
  final int reps;
  final int errors;
  final String state;
  final String feedback;

  factory PoseResult.fromJson(Map<String, dynamic> json) {
    final rawLandmarks = json['landmarks'] as List<dynamic>? ?? const [];
    final rawSegments = json['highlight_segments'] as List<dynamic>? ?? const [];

    return PoseResult(
      sessionId: (json['session_id'] as String?) ?? '',
      frameId: ((json['frame_id'] as num?) ?? 0).toInt(),
      modeUsed: (json['mode_used'] as String?) ?? 'EDGE',
      clientTsMs: ((json['client_ts_ms'] as num?) ?? 0).toInt(),
      inferenceMs: ((json['inference_ms'] as num?) ?? 0).toDouble(),
      payloadBytes: ((json['payload_bytes'] as num?) ?? 0).toInt(),
      poseDetected: (json['pose_detected'] as bool?) ?? false,
      landmarks: rawLandmarks
          .whereType<Map<String, dynamic>>()
          .map(PoseLandmark.fromJson)
          .toList(growable: false),
      highlightSegments: rawSegments
          .whereType<Map<String, dynamic>>()
          .map(HighlightSegment.fromJson)
          .toList(growable: false),
      reps: ((json['reps'] as num?) ?? 0).toInt(),
      errors: ((json['errors'] as num?) ?? 0).toInt(),
      state: (json['state'] as String?) ?? 'IDLE',
      feedback: (json['feedback'] as String?) ?? '',
    );
  }
}

/// Risposta a messaggio di controllo `ping`.
class WsPongMessage {
  const WsPongMessage({
    required this.modeUsed,
    required this.clientTsMs,
    required this.serverTsMs,
  });

  final String modeUsed;
  final int? clientTsMs;
  final int serverTsMs;

  factory WsPongMessage.fromJson(Map<String, dynamic> json) {
    return WsPongMessage(
      modeUsed: (json['mode_used'] as String?) ?? 'EDGE',
      clientTsMs: (json['client_ts_ms'] as num?)?.toInt(),
      serverTsMs: ((json['server_ts_ms'] as num?) ?? 0).toInt(),
    );
  }
}

/// Errore applicativo non fatale restituito dal backend (`type == "error"`).
class WsErrorMessage {
  const WsErrorMessage({
    required this.code,
    required this.message,
    required this.modeUsed,
    this.sessionId,
    this.frameId,
  });

  final String code;
  final String message;
  final String modeUsed;
  final String? sessionId;
  final int? frameId;

  factory WsErrorMessage.fromJson(Map<String, dynamic> json) {
    return WsErrorMessage(
      code: (json['code'] as String?) ?? 'unknown_error',
      message: (json['message'] as String?) ?? 'Errore backend.',
      modeUsed: (json['mode_used'] as String?) ?? 'EDGE',
      sessionId: json['session_id'] as String?,
      frameId: (json['frame_id'] as num?)?.toInt(),
    );
  }
}

/// Stato tipizzato per i messaggi server -> client del WebSocket `/ws/analyze`.
sealed class WsServerEvent {
  const WsServerEvent();
}

final class WsResultEvent extends WsServerEvent {
  const WsResultEvent(this.result);
  final PoseResult result;
}

final class WsPongEvent extends WsServerEvent {
  const WsPongEvent(this.pong);
  final WsPongMessage pong;
}

final class WsResetOkEvent extends WsServerEvent {
  const WsResetOkEvent(this.sessionId);
  final String sessionId;
}

final class WsErrorEvent extends WsServerEvent {
  const WsErrorEvent(this.error);
  final WsErrorMessage error;
}

final class WsDisconnectedEvent extends WsServerEvent {
  const WsDisconnectedEvent([this.reason]);
  final String? reason;
}
