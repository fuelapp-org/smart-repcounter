/// Esercizi supportati dall'overlay 2D dell'esoscheletro.
enum ExerciseType {
  pullUps('pull_ups'),
  pushUps('push_ups'),
  squats('squats'),
  curls('curls');

  const ExerciseType(this.id);
  final String id;

  static ExerciseType fromId(String? rawId) {
    final normalized = (rawId ?? '').trim().toLowerCase();
    return switch (normalized) {
      'pull_ups' ||
      'pull_up' ||
      'pullups' ||
      'trazioni' => ExerciseType.pullUps,
      'push_ups' ||
      'push_up' ||
      'pushups' ||
      'piegamenti' => ExerciseType.pushUps,
      'squats' || 'squat' => ExerciseType.squats,
      'curls' || 'curl' || 'bicep_curl' || 'bicep_curls' => ExerciseType.curls,
      _ => ExerciseType.squats,
    };
  }

  /// ID MediaPipe Pose dei giunti chiave per ciascun esercizio.
  Set<int> get keyJointIds => switch (this) {
    ExerciseType.pullUps => const {11, 12, 13, 14},
    ExerciseType.pushUps => const {11, 12, 13, 14, 23, 24, 27, 28},
    ExerciseType.squats => const {23, 24, 25, 26},
    ExerciseType.curls => const {11, 12, 13, 14, 15, 16},
  };
}

/// Singolo landmark MediaPipe Pose in coordinate normalizzate [0.0, 1.0].
class PoseLandmark {
  const PoseLandmark({
    required this.id,
    required this.x,
    required this.y,
    this.z = 0.0,
    this.visibility = 1.0,
  });

  final int id;
  final double x;
  final double y;
  final double z;
  final double visibility;

  factory PoseLandmark.fromJson(Map<String, dynamic> json) {
    final rawVis = json['visibility'] ?? json['confidence'];
    return PoseLandmark(
      id: (json['id'] as num).toInt(),
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      z: ((json['z'] as num?) ?? 0).toDouble(),
      visibility: rawVis is num ? rawVis.toDouble() : 1.0,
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
    this.isGoodForm = true,
    this.isBodyInFrame = true,
    this.activeJoints = const [],
    this.angles,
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
  final bool isGoodForm;
  final bool isBodyInFrame;
  final List<String> activeJoints;
  final Map<String, double>? angles;

  factory PoseResult.fromJson(Map<String, dynamic> json) {
    final rawLandmarks = json['landmarks'] as List<dynamic>? ?? const [];
    final rawSegments =
        json['highlight_segments'] as List<dynamic>? ?? const [];
    final rawActiveJoints = json['active_joints'] as List<dynamic>? ?? const [];
    final rawAngles = json['angles'];

    final parsedSegments = rawSegments
        .whereType<Map<String, dynamic>>()
        .map(HighlightSegment.fromJson)
        .toList(growable: false);

    final parsedAngles = rawAngles is Map
        ? <String, double>{
            for (final entry in rawAngles.entries)
              if (entry.value is num)
                entry.key.toString(): (entry.value as num).toDouble(),
          }
        : null;

    final hasErrorSegment = parsedSegments.any(
      (seg) => seg.severity == 'error',
    );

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
      highlightSegments: parsedSegments,
      reps: ((json['reps'] as num?) ?? 0).toInt(),
      errors: ((json['errors'] as num?) ?? 0).toInt(),
      state: (json['state'] as String?) ?? 'IDLE',
      feedback: (json['feedback'] as String?) ?? '',
      isGoodForm: (json['is_good_form'] as bool?) ?? !hasErrorSegment,
      isBodyInFrame: (json['is_body_in_frame'] as bool?) ?? true,
      activeJoints: rawActiveJoints
          .map((e) => e.toString())
          .toList(growable: false),
      angles: (parsedAngles != null && parsedAngles.isNotEmpty)
          ? parsedAngles
          : null,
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

/// Conferma server per i comandi di controllo sessione (`start`, `pause`, `end`).
class WsSessionAckMessage {
  const WsSessionAckMessage({
    required this.action,
    required this.sessionId,
    required this.modeUsed,
    required this.serverTsMs,
  });

  final String action;
  final String sessionId;
  final String modeUsed;
  final int serverTsMs;

  factory WsSessionAckMessage.fromJson(Map<String, dynamic> json) {
    return WsSessionAckMessage(
      action: (json['action'] as String?) ?? '',
      sessionId: (json['session_id'] as String?) ?? '',
      modeUsed: (json['mode_used'] as String?) ?? 'EDGE',
      serverTsMs: ((json['server_ts_ms'] as num?) ?? 0).toInt(),
    );
  }
}

final class WsSessionAckEvent extends WsServerEvent {
  const WsSessionAckEvent(this.ack);
  final WsSessionAckMessage ack;
}

/// Riepilogo finale restituito dal backend alla chiusura (`type == "summary"`).
class WsSummaryMessage {
  const WsSummaryMessage({
    required this.saved,
    required this.summary,
    this.sessionId,
    this.detail,
  });

  final bool saved;
  final String? sessionId;
  final Map<String, dynamic> summary;
  final String? detail;

  String get exercise => (summary['exercise'] as String?) ?? '';
  int get reps => ((summary['reps'] as num?) ?? 0).toInt();
  int get errors => ((summary['errors'] as num?) ?? 0).toInt();
  double get durationSec => ((summary['duration_sec'] as num?) ?? 0).toDouble();
  double get avgInferenceMs =>
      ((summary['avg_inference_ms'] as num?) ?? 0).toDouble();
  double get avgRttMs => ((summary['avg_rtt_ms'] as num?) ?? 0).toDouble();
  String get target => (summary['target'] as String?) ?? 'edge';

  factory WsSummaryMessage.fromJson(Map<String, dynamic> json) {
    final rawSummary = json['summary'];
    return WsSummaryMessage(
      saved: (json['saved'] as bool?) ?? false,
      sessionId: json['session_id'] as String?,
      summary: rawSummary is Map<String, dynamic>
          ? rawSummary
          : const <String, dynamic>{},
      detail: (json['detail'] as String?) ?? (json['error'] as String?),
    );
  }
}

final class WsSummaryEvent extends WsServerEvent {
  const WsSummaryEvent(this.summary);
  final WsSummaryMessage summary;
}

final class WsErrorEvent extends WsServerEvent {
  const WsErrorEvent(this.error);
  final WsErrorMessage error;
}

final class WsDisconnectedEvent extends WsServerEvent {
  const WsDisconnectedEvent([this.reason]);
  final String? reason;
}
