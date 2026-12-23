import math
import unittest

from app.fsm_exercises import AnalysisOutput, SessionManager
from app.main import _process_frame_sync
from app.schemas import FrameMessage, Landmark, normalize_exercise


def landmarks_for_elbow_angle(angle_deg: float) -> list[Landmark]:
    landmarks = [
        Landmark(id=index, x=0.5, y=0.5, z=0.0, visibility=0.0)
        for index in range(33)
    ]
    shoulder = (0.5, 0.25)
    elbow = (0.5, 0.5)
    theta = math.radians(180.0 - angle_deg)
    wrist = (
        elbow[0] + 0.15 * math.sin(theta),
        elbow[1] + 0.15 * math.cos(theta),
    )
    for index, (x, y) in zip((11, 13, 15), (shoulder, elbow, wrist)):
        landmarks[index] = Landmark(id=index, x=x, y=y, z=0.0, visibility=0.99)
    return landmarks


def frame_message(exercise: str = "pull_ups") -> FrameMessage:
    return FrameMessage(
        session_id="pullup-test",
        exercise=exercise,
        frame_id=0,
        timestamp_ms=1,
        image_b64="aW1hZ2U=",
    )


class PullupTests(unittest.TestCase):
    def test_pullup_id_and_aliases_normalize(self) -> None:
        self.assertEqual(normalize_exercise("pull_ups"), "pull_ups")
        self.assertEqual(normalize_exercise("pullup"), "pull_ups")
        self.assertEqual(frame_message().exercise, "pull_ups")

    def test_counts_only_full_hang_pull_hang_repetition(self) -> None:
        sessions = SessionManager()
        session_id = "full-rep"

        reps = [
            sessions.analyze(session_id, "pull_ups", landmarks_for_elbow_angle(angle)).reps
            for angle in (170.0, 120.0, 80.0, 110.0, 170.0)
        ]

        self.assertEqual(reps, [0, 0, 0, 0, 1])

    def test_does_not_count_partial_pullup(self) -> None:
        sessions = SessionManager()
        session_id = "partial-rep"

        reps = [
            sessions.analyze(session_id, "pull_ups", landmarks_for_elbow_angle(angle)).reps
            for angle in (170.0, 120.0, 140.0, 170.0)
        ]

        self.assertEqual(reps[-1], 0)

    def test_response_keeps_only_body_landmarks(self) -> None:
        class FakePipeline:
            def estimate_pose_from_bytes_timed(self, *args, **kwargs):
                return landmarks_for_elbow_angle(170.0), 1.0, 2.0

        class FakeSessions:
            landmark_count = 0

            def analyze(self, session_id, exercise, landmarks):
                self.landmark_count = len(landmarks)
                return AnalysisOutput(reps=0, errors=0, feedback="", state="IDLE")

        sessions = FakeSessions()
        result, _ = _process_frame_sync(
            FakePipeline(),
            sessions,
            frame=frame_message(),
            image_bytes=b"test",
            payload_bytes=100,
            mode_label="EDGE",
        )

        self.assertEqual(sessions.landmark_count, 33)
        self.assertEqual(
            {landmark.id for landmark in result.landmarks},
            {11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28},
        )


if __name__ == "__main__":
    unittest.main()
