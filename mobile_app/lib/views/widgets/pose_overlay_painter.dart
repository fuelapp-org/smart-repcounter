import 'package:material_ui/material_ui.dart';

import '../../models/pose_result.dart';

/// CustomPainter leggero che disegna l'esoscheletro 2D "base + semaforo"
/// sopra la preview della fotocamera o un placeholder scuro.
class PoseOverlayPainter extends CustomPainter {
  const PoseOverlayPainter({
    required this.result,
    this.exerciseType,
    this.visibilityThreshold = 0.35,
  });

  final PoseResult result;
  final ExerciseType? exerciseType;
  final double visibilityThreshold;

  /// Connessioni anatomiche principali (MediaPipe Pose 0..32).
  static const List<(int, int)> _baseConnections = <(int, int)>[
    (11, 12), // Spalle
    (11, 13), // Braccio sx
    (13, 15), // Avambraccio sx
    (12, 14), // Braccio dx
    (14, 16), // Avambraccio dx
    (11, 23), // Tronco sx
    (12, 24), // Tronco dx
    (23, 24), // Bacino
    (23, 25), // Coscia sx
    (25, 27), // Gamba sx
    (24, 26), // Coscia dx
    (26, 28), // Gamba dx
  ];

  static const Color _goodColor = Color(0xFF22C55E);
  static const Color _errorColor = Color(0xFFEF4444);
  static const double _angleMinVisibility = 0.5;
  static const double _frameMargin = 0.03;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !result.poseDetected || result.landmarks.isEmpty) {
      return;
    }

    final byId = <int, PoseLandmark>{
      for (final lm in result.landmarks) lm.id: lm,
    };

    final (keyJoints, keySegments) = _resolveKeyGeometry();
    final semaphoreColor = result.isGoodForm ? _goodColor : _errorColor;

    // 1. Base neutra: segmenti principali in bianco semi-trasparente.
    final baseLinePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final baseJointPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;

    for (final (a, b) in _baseConnections) {
      if (_containsSegment(keySegments, a, b)) continue;
      final la = byId[a];
      final lb = byId[b];
      if (!_isVisible(la) || !_isVisible(lb)) continue;
      canvas.drawLine(
        _toOffset(la!, size),
        _toOffset(lb!, size),
        baseLinePaint,
      );
    }

    // 2. Segmenti chiave dell'esercizio: linee piu spesse con colore semaforo.
    final keyLinePaint = Paint()
      ..color = semaphoreColor
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (final (a, b) in keySegments) {
      final la = byId[a];
      final lb = byId[b];
      if (!_isVisible(la) || !_isVisible(lb)) continue;
      canvas.drawLine(
        _toOffset(la!, size),
        _toOffset(lb!, size),
        keyLinePaint,
      );
    }

    // 3. Giunti base (piccoli) e giunti chiave (cerchietti piu grandi).
    final keyJointFillPaint = Paint()
      ..color = semaphoreColor
      ..style = PaintingStyle.fill;

    final keyJointBorderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    for (final lm in result.landmarks) {
      if (!_isVisible(lm)) continue;
      final center = _toOffset(lm, size);
      if (keyJoints.contains(lm.id)) {
        canvas.drawCircle(center, 7.5, keyJointFillPaint);
        canvas.drawCircle(center, 7.5, keyJointBorderPaint);
      } else {
        canvas.drawCircle(center, 3.5, baseJointPaint);
      }
    }

    // 4. Etichette angoli in gradi vicino ai giunti principali.
    final angles = result.angles;
    if (angles != null && angles.isNotEmpty) {
      _drawAngleLabels(canvas, size, byId, angles, semaphoreColor);
    }
  }

  bool _isVisible(PoseLandmark? lm) {
    return lm != null && lm.visibility >= visibilityThreshold;
  }

  bool _isEligibleForAngleLabel(PoseLandmark? lm) {
    if (lm == null) return false;
    if (lm.visibility < _angleMinVisibility) return false;
    return lm.x >= _frameMargin &&
        lm.x <= 1.0 - _frameMargin &&
        lm.y >= _frameMargin &&
        lm.y <= 1.0 - _frameMargin;
  }

  Offset _toOffset(PoseLandmark lm, Size size) {
    return Offset(
      lm.x.clamp(0.0, 1.0) * size.width,
      lm.y.clamp(0.0, 1.0) * size.height,
    );
  }

  bool _containsSegment(Set<(int, int)> segments, int a, int b) {
    return segments.contains((a, b)) || segments.contains((b, a));
  }

  /// Determina giunti e segmenti chiave a partire da `activeJoints` o dall'esercizio.
  (Set<int>, Set<(int, int)>) _resolveKeyGeometry() {
    if (result.activeJoints.isNotEmpty) {
      return _geometryFromActiveJoints(result.activeJoints);
    }

    final resolvedExercise = exerciseType ?? ExerciseType.squats;
    return switch (resolvedExercise) {
      // Trazioni: gomiti + spalle
      ExerciseType.pullUps => (
          resolvedExercise.keyJointIds,
          const {(11, 12), (11, 13), (12, 14)},
        ),
      // Piegamenti: gomiti + linea spalla-anca-caviglia
      ExerciseType.pushUps => (
          resolvedExercise.keyJointIds,
          const {
            (11, 13),
            (13, 15),
            (12, 14),
            (14, 16),
            (11, 23),
            (23, 25),
            (25, 27),
            (12, 24),
            (24, 26),
            (26, 28),
          },
        ),
      // Squat: ginocchia + anche
      ExerciseType.squats => (
          resolvedExercise.keyJointIds,
          const {(23, 24), (23, 25), (24, 26), (25, 27), (26, 28)},
        ),
      // Curl: gomiti + polsi/spalle
      ExerciseType.curls => (
          resolvedExercise.keyJointIds,
          const {(11, 13), (13, 15), (12, 14), (14, 16)},
        ),
    };
  }

  (Set<int>, Set<(int, int)>) _geometryFromActiveJoints(
    List<String> activeJoints,
  ) {
    final joints = <int>{};
    final segments = <(int, int)>{};

    for (final raw in activeJoints) {
      switch (raw.trim().toLowerCase()) {
        case 'shoulders' || 'spalle':
          joints.addAll(const {11, 12});
          segments.add(const (11, 12));
        case 'elbows' || 'gomiti':
          joints.addAll(const {13, 14});
          segments.addAll(const {(11, 13), (12, 14), (13, 15), (14, 16)});
        case 'wrists' || 'polsi':
          joints.addAll(const {15, 16});
          segments.addAll(const {(13, 15), (14, 16)});
        case 'hips' || 'anche' || 'fianchi':
          joints.addAll(const {23, 24});
          segments.addAll(const {(23, 24), (11, 23), (12, 24)});
        case 'knees' || 'ginocchia':
          joints.addAll(const {25, 26});
          segments.addAll(const {(23, 25), (24, 26), (25, 27), (26, 28)});
        case 'ankles' || 'caviglie':
          joints.addAll(const {27, 28});
          segments.addAll(const {(25, 27), (26, 28)});
        case 'body_line' || 'linea_corpo':
          joints.addAll(const {11, 12, 23, 24, 27, 28});
          segments.addAll(const {
            (11, 23),
            (23, 25),
            (25, 27),
            (12, 24),
            (24, 26),
            (26, 28),
          });
      }
    }

    return (joints, segments);
  }

  void _drawAngleLabels(
    Canvas canvas,
    Size size,
    Map<int, PoseLandmark> byId,
    Map<String, double> angles,
    Color accentColor,
  ) {
    for (final entry in angles.entries) {
      final anchor = _resolveAngleAnchor(entry.key, byId);
      if (anchor == null) continue;

      final textPainter = TextPainter(
        text: TextSpan(
          text: '${entry.value.round()}°',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      const hPad = 6.0;
      const vPad = 3.0;
      final pillW = textPainter.width + hPad * 2;
      final pillH = textPainter.height + vPad * 2;

      final jointPos = _toOffset(anchor, size);
      final rawLeft = jointPos.dx + 12;
      final rawTop = jointPos.dy - pillH / 2;

      final left = rawLeft.clamp(4.0, (size.width - pillW - 4.0).clamp(4.0, size.width));
      final top = rawTop.clamp(4.0, (size.height - pillH - 4.0).clamp(4.0, size.height));

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, pillW, pillH),
        const Radius.circular(8),
      );

      final bgPaint = Paint()
        ..color = Colors.black.withValues(alpha: 0.72)
        ..style = PaintingStyle.fill;

      final borderPaint = Paint()
        ..color = accentColor
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke;

      canvas.drawRRect(rect, bgPaint);
      canvas.drawRRect(rect, borderPaint);
      textPainter.paint(canvas, Offset(left + hPad, top + vPad));
    }
  }

  PoseLandmark? _resolveAngleAnchor(
    String key,
    Map<int, PoseLandmark> byId,
  ) {
    final normalized = key.trim().toLowerCase();
    final numericId = int.tryParse(normalized);
    if (numericId != null) {
      final lm = byId[numericId];
      return _isEligibleForAngleLabel(lm) ? lm : null;
    }

    final candidates = switch (normalized) {
      'left_shoulder' => const [11],
      'right_shoulder' => const [12],
      'shoulder' || 'shoulders' || 'spalla' => const [11, 12],
      'left_elbow' => const [13],
      'right_elbow' => const [14],
      'elbow' || 'elbows' || 'gomito' => const [13, 14],
      'left_wrist' => const [15],
      'right_wrist' => const [16],
      'wrist' || 'wrists' || 'polso' => const [15, 16],
      'left_hip' => const [23],
      'right_hip' => const [24],
      'hip' || 'hips' || 'anca' || 'body_line' => const [23, 24],
      'left_knee' => const [25],
      'right_knee' => const [26],
      'knee' || 'knees' || 'ginocchio' => const [25, 26],
      'left_ankle' => const [27],
      'right_ankle' => const [28],
      'ankle' || 'ankles' || 'caviglia' => const [27, 28],
      _ => const <int>[],
    };

    for (final id in candidates) {
      final lm = byId[id];
      if (_isEligibleForAngleLabel(lm)) return lm;
    }
    return null;
  }

  @override
  bool shouldRepaint(covariant PoseOverlayPainter oldDelegate) {
    return oldDelegate.result != result ||
        oldDelegate.exerciseType != exerciseType ||
        oldDelegate.visibilityThreshold != visibilityThreshold;
  }
}
