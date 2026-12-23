import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_app/models/pose_result.dart';
import 'package:mobile_app/viewmodels/workout_viewmodel.dart';
import 'package:mobile_app/views/widgets/pose_overlay_painter.dart';

PoseResult _makeResult({
  bool poseDetected = true,
  List<PoseLandmark>? landmarks,
  bool isGoodForm = true,
  List<String> activeJoints = const ['hips', 'knees'],
  Map<String, double>? angles = const {'left_knee': 92.0},
}) {
  return PoseResult(
    sessionId: 'test-sess',
    frameId: 1,
    modeUsed: 'DEMO',
    clientTsMs: 0,
    inferenceMs: 0,
    payloadBytes: 0,
    poseDetected: poseDetected,
    landmarks: landmarks ??
        const [
          PoseLandmark(id: 11, x: 0.4, y: 0.3, z: 0, visibility: 0.99),
          PoseLandmark(id: 12, x: 0.6, y: 0.3, z: 0, visibility: 0.99),
          PoseLandmark(id: 23, x: 0.42, y: 0.55, z: 0, visibility: 0.99),
          PoseLandmark(id: 24, x: 0.58, y: 0.55, z: 0, visibility: 0.99),
          PoseLandmark(id: 25, x: 0.38, y: 0.74, z: 0, visibility: 0.99),
          PoseLandmark(id: 26, x: 0.62, y: 0.74, z: 0, visibility: 0.99),
          PoseLandmark(id: 27, x: 0.4, y: 0.9, z: 0, visibility: 0.99),
          PoseLandmark(id: 28, x: 0.6, y: 0.9, z: 0, visibility: 0.99),
        ],
    highlightSegments: const [],
    reps: 1,
    errors: isGoodForm ? 0 : 1,
    state: isGoodForm ? 'GOOD_FORM' : 'FORM_ERROR',
    feedback: 'ok',
    isGoodForm: isGoodForm,
    activeJoints: activeJoints,
    angles: angles,
  );
}

void main() {
  group('PoseOverlayPainter', () {
    test('does not crash when landmarks are empty or poseDetected is false', () {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      const emptyPainter = PoseOverlayPainter(
        result: PoseResult(
          sessionId: 's',
          frameId: 0,
          modeUsed: 'EDGE',
          clientTsMs: 0,
          inferenceMs: 0,
          payloadBytes: 0,
          poseDetected: false,
          landmarks: [],
          highlightSegments: [],
          reps: 0,
          errors: 0,
          state: 'IDLE',
          feedback: '',
        ),
        exerciseType: ExerciseType.squats,
      );

      emptyPainter.paint(canvas, const Size(360, 640));
      recorder.endRecording();
    });

    test('paints good and error forms with angle labels cleanly', () {
      for (final good in [true, false]) {
        for (final exercise in ExerciseType.values) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final painter = PoseOverlayPainter(
            result: _makeResult(
              isGoodForm: good,
              activeJoints: const [],
            ),
            exerciseType: exercise,
          );
          painter.paint(canvas, const Size(400, 700));
          recorder.endRecording();
        }
      }
    });

    test('shouldRepaint detects changes in result or exerciseType', () {
      final r1 = _makeResult(isGoodForm: true);
      final r2 = _makeResult(isGoodForm: false);

      final p1 = PoseOverlayPainter(
        result: r1,
        exerciseType: ExerciseType.squats,
      );
      final p1Same = PoseOverlayPainter(
        result: r1,
        exerciseType: ExerciseType.squats,
      );
      final p2 = PoseOverlayPainter(
        result: r2,
        exerciseType: ExerciseType.squats,
      );
      final p3 = PoseOverlayPainter(
        result: r1,
        exerciseType: ExerciseType.pushUps,
      );

      expect(p1.shouldRepaint(p1Same), isFalse);
      expect(p1.shouldRepaint(p2), isTrue);
      expect(p1.shouldRepaint(p3), isTrue);
    });
  });

  group('PoseResult.fromJson', () {
    test('parses optional active_joints, angles, and derives isGoodForm', () {
      final json = <String, dynamic>{
        'session_id': 's1',
        'frame_id': 4,
        'mode_used': 'EDGE',
        'client_ts_ms': 100,
        'inference_ms': 22.5,
        'payload_bytes': 1024,
        'pose_detected': true,
        'landmarks': [
          {'id': 25, 'x': 0.4, 'y': 0.7, 'z': 0.0, 'visibility': 0.95},
        ],
        'highlight_segments': [
          {
            'start_idx': 23,
            'end_idx': 25,
            'severity': 'error',
            'label': 'knee_valgus',
          },
        ],
        'active_joints': ['hips', 'knees'],
        'angles': {'left_knee': 95},
        'reps': 2,
        'errors': 1,
        'state': 'BOTTOM',
        'feedback': 'Ginocchia in linea',
      };

      final parsed = PoseResult.fromJson(json);
      expect(parsed.isGoodForm, isFalse);
      expect(parsed.isBodyInFrame, isTrue);
      expect(parsed.activeJoints, equals(['hips', 'knees']));
      expect(parsed.angles?['left_knee'], equals(95.0));
    });

    test('defaults landmark visibility to 1.0 when omitted', () {
      final lm = PoseLandmark.fromJson(const {'id': 11, 'x': 0.5, 'y': 0.4});
      expect(lm.visibility, equals(1.0));
    });
  });

  group('WorkoutViewModel.checkBodyInFrame', () {
    test('returns true when all key joints are visible and inside margins', () {
      final vm = WorkoutViewModel();
      final result = _makeResult();
      expect(vm.checkBodyInFrame(result, ExerciseType.squats), isTrue);
      vm.dispose();
    });

    test('returns false when a key joint is missing, low visibility, or near edge', () {
      final vm = WorkoutViewModel();

      final missingJoint = _makeResult(
        landmarks: const [
          PoseLandmark(id: 23, x: 0.42, y: 0.55),
          PoseLandmark(id: 24, x: 0.58, y: 0.55),
          PoseLandmark(id: 25, x: 0.38, y: 0.74),
          // id 26 mancante
        ],
      );
      expect(vm.checkBodyInFrame(missingJoint, ExerciseType.squats), isFalse);

      final lowVis = _makeResult(
        landmarks: const [
          PoseLandmark(id: 23, x: 0.42, y: 0.55, visibility: 0.9),
          PoseLandmark(id: 24, x: 0.58, y: 0.55, visibility: 0.9),
          PoseLandmark(id: 25, x: 0.38, y: 0.74, visibility: 0.4),
          PoseLandmark(id: 26, x: 0.62, y: 0.74, visibility: 0.9),
        ],
      );
      expect(vm.checkBodyInFrame(lowVis, ExerciseType.squats), isFalse);

      final nearEdge = _makeResult(
        landmarks: const [
          PoseLandmark(id: 23, x: 0.42, y: 0.55),
          PoseLandmark(id: 24, x: 0.58, y: 0.55),
          PoseLandmark(id: 25, x: 0.38, y: 0.98),
          PoseLandmark(id: 26, x: 0.62, y: 0.74),
        ],
      );
      expect(vm.checkBodyInFrame(nearEdge, ExerciseType.squats), isFalse);

      vm.dispose();
    });

    test('ignores non-key joints outside margins', () {
      final vm = WorkoutViewModel();
      final result = _makeResult(
        landmarks: const [
          PoseLandmark(id: 11, x: 0.4, y: 0.3, visibility: 0.95),
          PoseLandmark(id: 12, x: 0.6, y: 0.3, visibility: 0.95),
          PoseLandmark(id: 13, x: 0.3, y: 0.25, visibility: 0.95),
          PoseLandmark(id: 14, x: 0.7, y: 0.25, visibility: 0.95),
          // Caviglia fuori inquadratura, ma non e giunto chiave per pullUps
          PoseLandmark(id: 27, x: 0.4, y: 0.99, visibility: 0.2),
        ],
      );
      expect(vm.checkBodyInFrame(result, ExerciseType.pullUps), isTrue);
      vm.dispose();
    });
  });
}
