"""Image decoding, orientation correction, MediaPipe pose estimation, smoothing, and angles."""

from __future__ import annotations

import base64
import binascii
import logging
import math
import os
import threading
import time
from dataclasses import dataclass, field
from typing import Optional

import numpy as np

from .schemas import Landmark, RotationType

logger = logging.getLogger(__name__)

# Optional heavy CV/ML imports so schema/FSM tests can run without MediaPipe installed locally.
try:
    import cv2  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - runtime dependency in container
    cv2 = None  # type: ignore[assignment]

try:
    import mediapipe as mp  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - runtime dependency in container
    mp = None  # type: ignore[assignment]


class ImageDecodeError(ValueError):
    """Raised when a frame payload cannot be decoded as JPEG/WebP."""


class PoseBackendUnavailableError(RuntimeError):
    """Raised when OpenCV or MediaPipe is unavailable in the runtime environment."""


# Standard MediaPipe Pose landmark indices.
LEFT_SHOULDER = 11
RIGHT_SHOULDER = 12
LEFT_ELBOW = 13
RIGHT_ELBOW = 14
LEFT_WRIST = 15
RIGHT_WRIST = 16
LEFT_HIP = 23
RIGHT_HIP = 24
LEFT_KNEE = 25
RIGHT_KNEE = 26
LEFT_ANKLE = 27
RIGHT_ANKLE = 28


def _clamp01(value: float) -> float:
    return max(0.0, min(1.0, float(value)))


def decode_base64_image(image_b64: str) -> bytes:
    """Decode a Base64 string (raw or JPEG/WebP data URI) into raw image bytes."""
    if not image_b64 or not image_b64.strip():
        raise ImageDecodeError("Campo image_b64 vuoto.")

    raw = image_b64.strip()
    if raw.startswith("data:"):
        if "," not in raw:
            raise ImageDecodeError("Data URI malformato per image_b64.")
        header, raw = raw.split(",", 1)
        header_lower = header.lower()
        if (
            "image/jpeg" not in header_lower
            and "image/jpg" not in header_lower
            and "image/webp" not in header_lower
        ):
            raise ImageDecodeError(f"Formato data URI non supportato: {header}")

    try:
        return base64.b64decode(raw, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ImageDecodeError(f"Base64 immagine non valido: {exc}") from exc


def is_supported_image_bytes(data: bytes) -> bool:
    """Fast magic-byte check accepting only JPEG or WebP."""
    if len(data) < 12:
        return False
    is_jpeg = data[0:3] == b"\xff\xd8\xff"
    is_webp = data[0:4] == b"RIFF" and data[8:12] == b"WEBP"
    return is_jpeg or is_webp


def apply_orientation(
    frame_bgr: np.ndarray,
    rotation_deg: RotationType = 0,
    is_mirrored: bool = False,
) -> np.ndarray:
    """Rotate and optionally mirror a decoded frame so MediaPipe sees an upright image."""
    if rotation_deg == 0 and not is_mirrored:
        return frame_bgr
    if cv2 is None:
        raise PoseBackendUnavailableError("opencv-python-headless non installato.")

    out = frame_bgr
    if rotation_deg == 90:
        out = cv2.rotate(out, cv2.ROTATE_90_CLOCKWISE)
    elif rotation_deg == 180:
        out = cv2.rotate(out, cv2.ROTATE_180)
    elif rotation_deg == 270:
        out = cv2.rotate(out, cv2.ROTATE_90_COUNTERCLOCKWISE)

    if is_mirrored:
        out = cv2.flip(out, 1)
    return out


def decode_image_bytes(
    data: bytes,
    rotation_deg: RotationType = 0,
    is_mirrored: bool = False,
) -> np.ndarray:
    """Decode JPEG/WebP bytes into an upright BGR OpenCV image array."""
    if not data:
        raise ImageDecodeError("Byte immagine vuoti.")
    if not is_supported_image_bytes(data):
        raise ImageDecodeError("Formato non supportato: inviare solo JPEG o WebP.")
    if cv2 is None:
        raise PoseBackendUnavailableError("opencv-python-headless non installato.")

    np_buf = np.frombuffer(data, dtype=np.uint8)
    frame_bgr = cv2.imdecode(np_buf, cv2.IMREAD_COLOR)
    if frame_bgr is None or frame_bgr.size == 0:
        raise ImageDecodeError("Impossibile decodificare il frame JPEG/WebP.")
    return apply_orientation(frame_bgr, rotation_deg=rotation_deg, is_mirrored=is_mirrored)


def calculate_angle(
    a: Landmark | tuple[float, float],
    b: Landmark | tuple[float, float],
    c: Landmark | tuple[float, float],
) -> Optional[float]:
    """Calculate the interior joint angle ABC in degrees [0.0, 180.0]."""
    ax, ay = (a.x, a.y) if isinstance(a, Landmark) else (a[0], a[1])
    bx, by = (b.x, b.y) if isinstance(b, Landmark) else (b[0], b[1])
    cx, cy = (c.x, c.y) if isinstance(c, Landmark) else (c[0], c[1])

    ba = np.array([ax - bx, ay - by], dtype=np.float64)
    bc = np.array([cx - bx, cy - by], dtype=np.float64)
    norm_ba = float(np.linalg.norm(ba))
    norm_bc = float(np.linalg.norm(bc))
    if norm_ba < 1e-6 or norm_bc < 1e-6:
        return None

    cos_angle = float(np.dot(ba, bc) / (norm_ba * norm_bc))
    cos_angle = max(-1.0, min(1.0, cos_angle))
    return float(math.degrees(math.acos(cos_angle)))


def calculate_vertical_inclination(upper: Landmark, lower: Landmark) -> Optional[float]:
    """Angle in degrees between segment (lower -> upper) and upward vertical (0, -1)."""
    vx = upper.x - lower.x
    vy = upper.y - lower.y
    norm = math.hypot(vx, vy)
    if norm < 1e-6:
        return None
    cos_angle = max(-1.0, min(1.0, (-vy) / norm))
    return float(math.degrees(math.acos(cos_angle)))


def min_visibility(landmarks: list[Landmark], indices: tuple[int, ...]) -> float:
    """Return the lowest visibility score among the requested landmark indices."""
    if not landmarks:
        return 0.0
    by_id = {lm.id: lm for lm in landmarks}
    return min((by_id[idx].visibility if idx in by_id else 0.0) for idx in indices)


@dataclass
class _SessionSmoother:
    """Per-session EMA smoothing state."""

    landmarks: list[Landmark] = field(default_factory=list)
    last_seen: float = field(default_factory=time.monotonic)


class PosePipeline:
    """Thread-safe MediaPipe Pose estimator with orientation handling and per-session EMA smoothing."""

    def __init__(
        self,
        model_complexity: Optional[int] = None,
        min_detection_confidence: Optional[float] = None,
        min_tracking_confidence: Optional[float] = None,
        smoothing_alpha: Optional[float] = None,
        min_visibility_threshold: Optional[float] = None,
        session_ttl_s: float = 1800.0,
    ) -> None:
        self.model_complexity = (
            model_complexity
            if model_complexity is not None
            else int(os.getenv("MEDIAPIPE_MODEL_COMPLEXITY", "1"))
        )
        self.min_detection_confidence = (
            min_detection_confidence
            if min_detection_confidence is not None
            else float(os.getenv("MIN_DETECTION_CONFIDENCE", "0.5"))
        )
        self.min_tracking_confidence = (
            min_tracking_confidence
            if min_tracking_confidence is not None
            else float(os.getenv("MIN_TRACKING_CONFIDENCE", "0.5"))
        )
        self.smoothing_alpha = (
            smoothing_alpha
            if smoothing_alpha is not None
            else float(os.getenv("SMOOTHING_ALPHA", "0.45"))
        )
        self.min_visibility_threshold = (
            min_visibility_threshold
            if min_visibility_threshold is not None
            else float(os.getenv("MIN_VISIBILITY", "0.5"))
        )
        self.session_ttl_s = session_ttl_s

        self._pose_lock = threading.Lock()
        self._smoother_lock = threading.Lock()
        self._smoothers: dict[str, _SessionSmoother] = {}
        self._pose = None

        if mp is not None and hasattr(mp, "solutions") and hasattr(mp.solutions, "pose"):
            self._pose = mp.solutions.pose.Pose(
                static_image_mode=False,
                model_complexity=self.model_complexity,
                smooth_landmarks=True,
                enable_segmentation=False,
                min_detection_confidence=self.min_detection_confidence,
                min_tracking_confidence=self.min_tracking_confidence,
            )
            logger.info(
                "MediaPipe Pose initialized (complexity=%s, det=%.2f, track=%.2f, alpha=%.2f)",
                self.model_complexity,
                self.min_detection_confidence,
                self.min_tracking_confidence,
                self.smoothing_alpha,
            )
        else:
            logger.warning(
                "MediaPipe solutions.pose not available. Install mediapipe==0.10.21 for inference."
            )

    @property
    def pose_ready(self) -> bool:
        return self._pose is not None and cv2 is not None

    def smooth_landmarks(self, session_id: str, raw_landmarks: list[Landmark]) -> list[Landmark]:
        """Apply per-session EMA smoothing; re-anchor directly after low-visibility gaps."""
        if not raw_landmarks:
            return []

        alpha = max(0.05, min(1.0, self.smoothing_alpha))
        now = time.monotonic()

        with self._smoother_lock:
            self._evict_stale_locked(now)
            state = self._smoothers.get(session_id)
            if state is None or len(state.landmarks) != len(raw_landmarks):
                smoothed = list(raw_landmarks)
                self._smoothers[session_id] = _SessionSmoother(landmarks=smoothed, last_seen=now)
                return smoothed

            smoothed = []
            for prev, curr in zip(state.landmarks, raw_landmarks):
                if (
                    curr.id != prev.id
                    or curr.visibility < self.min_visibility_threshold
                    or prev.visibility < self.min_visibility_threshold
                ):
                    smoothed.append(curr)
                else:
                    smoothed.append(
                        Landmark(
                            id=curr.id,
                            x=_clamp01(alpha * curr.x + (1.0 - alpha) * prev.x),
                            y=_clamp01(alpha * curr.y + (1.0 - alpha) * prev.y),
                            z=alpha * curr.z + (1.0 - alpha) * prev.z,
                            visibility=_clamp01(
                                alpha * curr.visibility + (1.0 - alpha) * prev.visibility
                            ),
                        )
                    )
            state.landmarks = smoothed
            state.last_seen = now
            return smoothed

    def estimate_pose_from_bgr(
        self,
        session_id: str,
        frame_bgr: np.ndarray,
    ) -> tuple[list[Landmark], float]:
        """Run MediaPipe Pose on an already-decoded BGR frame and return (landmarks, pose_ms)."""
        if not self.pose_ready:
            raise PoseBackendUnavailableError("Backend MediaPipe Pose non inizializzato.")

        frame_rgb = cv2.cvtColor(frame_bgr, cv2.COLOR_BGR2RGB)
        frame_rgb.flags.writeable = False

        t1 = time.perf_counter()
        with self._pose_lock:
            results = self._pose.process(frame_rgb)
        pose_ms = round((time.perf_counter() - t1) * 1000.0, 2)

        if not results.pose_landmarks or not results.pose_landmarks.landmark:
            return [], pose_ms

        raw_landmarks = [
            Landmark(
                id=idx,
                x=_clamp01(lm.x),
                y=_clamp01(lm.y),
                z=float(lm.z),
                visibility=_clamp01(getattr(lm, "visibility", 1.0)),
            )
            for idx, lm in enumerate(results.pose_landmarks.landmark)
        ]
        return self.smooth_landmarks(session_id, raw_landmarks), pose_ms

    def estimate_pose_from_bytes_timed(
        self,
        session_id: str,
        image_bytes: bytes,
        *,
        rotation_deg: RotationType = 0,
        is_mirrored: bool = False,
    ) -> tuple[list[Landmark], float, float]:
        """Decode JPEG/WebP bytes, run MediaPipe Pose, and return (landmarks, decode_ms, pose_ms)."""
        t0 = time.perf_counter()
        frame_bgr = decode_image_bytes(
            image_bytes,
            rotation_deg=rotation_deg,
            is_mirrored=is_mirrored,
        )
        decode_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        landmarks, pose_ms = self.estimate_pose_from_bgr(session_id, frame_bgr)
        return landmarks, decode_ms, pose_ms

    def estimate_pose_from_bytes(
        self,
        session_id: str,
        image_bytes: bytes,
        *,
        rotation_deg: RotationType = 0,
        is_mirrored: bool = False,
    ) -> list[Landmark]:
        """Decode JPEG/WebP bytes, orient upright, run MediaPipe Pose, and smooth landmarks."""
        landmarks, _, _ = self.estimate_pose_from_bytes_timed(
            session_id,
            image_bytes,
            rotation_deg=rotation_deg,
            is_mirrored=is_mirrored,
        )
        return landmarks

    def reset_session(self, session_id: str) -> None:
        with self._smoother_lock:
            self._smoothers.pop(session_id, None)

    def _evict_stale_locked(self, now: float) -> None:
        expired = [sid for sid, st in self._smoothers.items() if now - st.last_seen > self.session_ttl_s]
        for sid in expired:
            del self._smoothers[sid]

    def close(self) -> None:
        with self._pose_lock:
            if self._pose is not None:
                self._pose.close()
                self._pose = None
        with self._smoother_lock:
            self._smoothers.clear()