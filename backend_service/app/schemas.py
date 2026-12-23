"""Pydantic schemas aligned with docs/protocol.md (WebSocket v1 contract)."""

from __future__ import annotations

from typing import Any, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

ExerciseType = Literal["squats", "curl", "push_ups", "pull_ups"]
ModeType = Literal["EDGE", "CLOUD", "AUTO"]
NodeModeType = Literal["EDGE", "CLOUD"]
ImageFormatType = Literal["jpeg", "webp"]
RotationType = Literal[0, 90, 180, 270]
SeverityType = Literal["info", "warning", "error"]
ErrorCodeType = Literal[
    "validation_error",
    "unsupported_exercise",
    "invalid_image",
    "payload_too_large",
    "timeout",
    "backend_unavailable",
    "unauthorized",
]

_EXERCISE_ALIASES: dict[str, ExerciseType] = {
    "squats": "squats",
    "squat": "squats",
    "curl": "curl",
    "curls": "curl",
    "bicep_curl": "curl",
    "bicep_curls": "curl",
    "push_ups": "push_ups",
    "push_up": "push_ups",
    "pushups": "push_ups",
    "pushup": "push_ups",
    "pull_ups": "pull_ups",
    "pull_up": "pull_ups",
    "pullups": "pull_ups",
    "pullup": "pull_ups",
}


class UnsupportedExerciseError(ValueError):
    """Raised when an exercise ID is not supported by the current backend."""


def normalize_exercise(value: str) -> ExerciseType:
    """Normalize exercise names (matching mobile_app IDs) to canonical form."""
    key = value.strip().lower()
    if key not in _EXERCISE_ALIASES:
        supported = ", ".join(sorted(set(_EXERCISE_ALIASES.values())))
        raise UnsupportedExerciseError(f"Unsupported exercise '{value}'. Supported: {supported}")
    return _EXERCISE_ALIASES[key]


def normalize_mode(value: str) -> ModeType:
    """Normalize routing/execution mode labels to uppercase enum values."""
    upper = value.strip().upper()
    if upper not in ("EDGE", "CLOUD", "AUTO"):
        raise ValueError(f"Unsupported mode '{value}'. Expected EDGE, CLOUD, or AUTO.")
    return upper  # type: ignore[return-value]


class Landmark(BaseModel):
    """Normalized MediaPipe pose landmark (0.0-1.0 coordinates + visibility)."""

    id: int = Field(..., ge=0, le=32, description="MediaPipe landmark index [0, 32].")
    x: float = Field(..., ge=0.0, le=1.0, description="Normalized horizontal coordinate [0.0, 1.0].")
    y: float = Field(..., ge=0.0, le=1.0, description="Normalized vertical coordinate [0.0, 1.0].")
    z: float = Field(0.0, description="Relative depth coordinate from MediaPipe.")
    visibility: float = Field(..., ge=0.0, le=1.0, description="Landmark visibility score [0.0, 1.0].")


class HighlightSegment(BaseModel):
    """Bone/joint segment to highlight on the Flutter overlay."""

    start_idx: int = Field(..., ge=0, le=32)
    end_idx: int = Field(..., ge=0, le=32)
    severity: SeverityType = "info"
    label: str


class FrameMessage(BaseModel):
    """Client -> Server WebSocket message carrying a single encoded frame."""

    type: Literal["frame"] = "frame"
    session_id: str = Field(..., min_length=1, max_length=128)
    user_id: str = Field("anonymous", min_length=1, max_length=128)
    exercise: ExerciseType
    frame_id: int = Field(..., ge=0)
    timestamp_ms: int = Field(..., ge=0)
    mode: ModeType = "AUTO"
    format: ImageFormatType = "jpeg"
    rotation_deg: RotationType = 0
    is_mirrored: bool = False
    image_b64: str = Field(..., min_length=1)

    @field_validator("exercise", mode="before")
    @classmethod
    def _validate_exercise(cls, value: str) -> str:
        return normalize_exercise(str(value))

    @field_validator("mode", mode="before")
    @classmethod
    def _validate_mode(cls, value: str) -> str:
        return normalize_mode(str(value))

    @field_validator("format", mode="before")
    @classmethod
    def _validate_format(cls, value: str) -> str:
        lower = str(value).strip().lower()
        if lower == "jpg":
            lower = "jpeg"
        if lower not in ("jpeg", "webp"):
            raise ValueError(f"Unsupported format '{value}'. Expected 'jpeg' or 'webp'.")
        return lower


class ResultMessage(BaseModel):
    """Server -> Client WebSocket response mapped directly to Flutter PoseResult."""

    type: Literal["result"] = "result"
    session_id: str
    frame_id: int
    mode_used: NodeModeType
    client_ts_ms: int
    inference_ms: float = Field(0.0, ge=0.0)
    payload_bytes: int = Field(0, ge=0)
    pose_detected: bool = False
    landmarks: list[Landmark] = Field(default_factory=list)
    highlight_segments: list[HighlightSegment] = Field(default_factory=list)
    reps: int = Field(0, ge=0)
    errors: int = Field(0, ge=0)
    state: str = "IDLE"
    feedback: str = ""


class PongMessage(BaseModel):
    """Server -> Client response to a WebSocket ping."""

    type: Literal["pong"] = "pong"
    mode_used: NodeModeType
    client_ts_ms: Optional[int] = None
    server_ts_ms: int


class ResetOkMessage(BaseModel):
    """Server -> Client confirmation after resetting a session."""

    type: Literal["reset_ok"] = "reset_ok"
    session_id: str


class SummaryWsMessage(BaseModel):
    """Server -> Client final session summary sent on WebSocket `stop`."""

    type: Literal["summary"] = "summary"
    saved: bool = False
    session_id: Optional[str] = None
    summary: dict[str, Any] = Field(default_factory=dict)
    detail: Optional[str] = None


class ErrorMessage(BaseModel):
    """Server -> Client non-fatal WebSocket error message."""

    type: Literal["error"] = "error"
    code: ErrorCodeType
    message: str
    session_id: Optional[str] = None
    frame_id: Optional[int] = None
    mode_used: NodeModeType


class Summary(BaseModel):
    """Summary-only workout JSON for POST /summary (strictly no frames or landmarks)."""

    model_config = ConfigDict(extra="forbid")

    session_id: str = Field(..., min_length=1, max_length=128)
    user_id: str = Field("anonymous", min_length=1, max_length=128)
    exercise: ExerciseType
    total_reps: int = Field(..., ge=0)
    total_errors: int = Field(..., ge=0)
    duration_s: float = Field(..., ge=0.0)
    avg_rtt_ms: float = Field(..., ge=0.0)
    mode_counts: dict[str, int] = Field(default_factory=dict)

    @field_validator("exercise", mode="before")
    @classmethod
    def _validate_exercise(cls, value: str) -> str:
        return normalize_exercise(str(value))

    @field_validator("mode_counts")
    @classmethod
    def _validate_mode_counts(cls, value: dict[str, int]) -> dict[str, int]:
        normalized: dict[str, int] = {}
        for key, count in value.items():
            norm_key = normalize_mode(str(key))
            if count < 0:
                raise ValueError(f"mode_counts['{key}'] must be >= 0.")
            normalized[norm_key] = normalized.get(norm_key, 0) + count
        return normalized


class SummaryResponse(BaseModel):
    """Response returned by POST /summary."""

    status: Literal["ok"] = "ok"
    session_id: str
    mode_used: NodeModeType
    firebase_synced: bool
    firebase_backend: Optional[str] = None
    document_path: Optional[str] = None
    detail: Optional[str] = None


class HealthResponse(BaseModel):
    """Response returned by GET /health."""

    status: Literal["ok"] = "ok"
    mode_label: NodeModeType
    pose_ready: bool
    firebase_enabled: bool
    firebase_backend: Optional[str] = None
    active_sessions: int = 0
    version: str = "1.0.0"
