"""Per-session finite state machines for squats, curl, push_ups, and pull_ups."""

from __future__ import annotations

import threading
import time
from dataclasses import dataclass, field
from typing import Literal

from .pose_pipeline import (
    LEFT_ANKLE,
    LEFT_ELBOW,
    LEFT_HIP,
    LEFT_KNEE,
    LEFT_SHOULDER,
    LEFT_WRIST,
    RIGHT_ANKLE,
    RIGHT_ELBOW,
    RIGHT_HIP,
    RIGHT_KNEE,
    RIGHT_SHOULDER,
    RIGHT_WRIST,
    calculate_angle,
    calculate_vertical_inclination,
    min_visibility,
)
from .schemas import ExerciseType, HighlightSegment, Landmark, normalize_exercise

# Biomechanical thresholds (degrees / ratios).
CURL_DOWN_ANGLE = 150.0
CURL_UP_ANGLE = 48.0
CURL_PARTIAL_PEAK_MIN = 55.0
CURL_PARTIAL_PEAK_MAX = 115.0
CURL_MAX_UPPER_ARM_SWING_DEG = 35.0

SQUAT_STANDING_ANGLE = 158.0
SQUAT_BOTTOM_ANGLE = 98.0
SQUAT_SHALLOW_MIN = 105.0
SQUAT_SHALLOW_MAX = 140.0
SQUAT_MAX_TORSO_LEAN_DEG = 45.0
SQUAT_KNEE_VALGUS_RATIO = 0.72

PUSHUP_UP_ANGLE = 155.0
PUSHUP_DOWN_ANGLE = 92.0
PUSHUP_SHALLOW_MIN = 100.0
PUSHUP_SHALLOW_MAX = 138.0
PUSHUP_MIN_BODY_LINE_ANGLE = 152.0

PULLUP_HANG_ANGLE = 150.0
PULLUP_TOP_ANGLE = 90.0

MIN_VISIBILITY_DEFAULT = 0.5
STATE_HYSTERESIS_DEG = 5.0


@dataclass
class AnalysisOutput:
    """Output produced by a single FSM update."""

    reps: int
    errors: int
    feedback: str
    highlight_segments: list[HighlightSegment] = field(default_factory=list)
    state: str = "IDLE"


@dataclass
class SessionState:
    """Isolated exercise FSM state bound to a single session_id."""

    session_id: str
    exercise: ExerciseType
    state: str = "IDLE"
    reps: int = 0
    errors: int = 0
    cycle_min_angle: float = 180.0
    cycle_max_angle: float = 0.0
    reached_peak: bool = False
    error_flags_in_cycle: set[str] = field(default_factory=set)
    low_vis_frames: int = 0
    last_feedback: str = ""
    last_seen: float = field(default_factory=time.monotonic)

    def reset_cycle(self, initial_angle: float) -> None:
        self.cycle_min_angle = initial_angle
        self.cycle_max_angle = initial_angle
        self.reached_peak = False
        self.error_flags_in_cycle.clear()

    def reset_all(self, exercise: ExerciseType) -> None:
        self.exercise = exercise
        self.state = "IDLE"
        self.reps = 0
        self.errors = 0
        self.low_vis_frames = 0
        self.last_feedback = ""
        self.reset_cycle(180.0)


def _landmark_map(landmarks: list[Landmark]) -> dict[int, Landmark]:
    return {lm.id: lm for lm in landmarks}


def _select_best_side(
    landmarks: list[Landmark],
    left_indices: tuple[int, ...],
    right_indices: tuple[int, ...],
) -> tuple[Literal["left", "right"], float]:
    left_vis = min_visibility(landmarks, left_indices)
    right_vis = min_visibility(landmarks, right_indices)
    return ("left", left_vis) if left_vis >= right_vis else ("right", right_vis)


def _update_curl(
    session: SessionState,
    landmarks: list[Landmark],
    min_vis: float,
) -> AnalysisOutput:
    lm_map = _landmark_map(landmarks)
    left_idx = (LEFT_SHOULDER, LEFT_ELBOW, LEFT_WRIST, LEFT_HIP)
    right_idx = (RIGHT_SHOULDER, RIGHT_ELBOW, RIGHT_WRIST, RIGHT_HIP)
    side, visibility = _select_best_side(landmarks, left_idx, right_idx)
    shoulder_i, elbow_i, wrist_i, hip_i = left_idx if side == "left" else right_idx

    if visibility < min_vis:
        session.low_vis_frames += 1
        return AnalysisOutput(
            reps=session.reps,
            errors=session.errors,
            feedback="Inquadra meglio spalla, gomito e polso.",
            highlight_segments=[
                HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="warning", label="low_visibility"),
                HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="warning", label="low_visibility"),
            ],
            state=session.state,
        )

    session.low_vis_frames = 0
    shoulder, elbow, wrist, hip = lm_map[shoulder_i], lm_map[elbow_i], lm_map[wrist_i], lm_map[hip_i]
    elbow_angle = calculate_angle(shoulder, elbow, wrist)
    upper_arm_swing = calculate_angle(hip, shoulder, elbow)
    if elbow_angle is None:
        return AnalysisOutput(session.reps, session.errors, "Angolo del gomito non disponibile.", [], session.state)

    highlights = [
        HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="info", label="upper_arm"),
        HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="info", label="forearm"),
    ]
    feedback = session.last_feedback or "Pronto: estendi il braccio per iniziare il curl."

    if session.state == "IDLE":
        if elbow_angle >= CURL_DOWN_ANGLE:
            session.state = "DOWN"
            session.reset_cycle(elbow_angle)
            feedback = "Ottima posizione iniziale. Esegui la flessione."
        else:
            feedback = "Distendi completamente il braccio per iniziare."
        session.last_feedback = feedback
        return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)

    if (
        upper_arm_swing is not None
        and upper_arm_swing > CURL_MAX_UPPER_ARM_SWING_DEG
        and session.state in ("MOVING_UP", "UP", "MOVING_DOWN")
    ):
        highlights[0] = HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="error", label="elbow_swing")
        highlights.append(HighlightSegment(start_idx=hip_i, end_idx=shoulder_i, severity="error", label="elbow_swing"))
        feedback = "Tieni il gomito fermo lungo il fianco (evita oscillazioni)."
        if "elbow_swing" not in session.error_flags_in_cycle:
            session.errors += 1
            session.error_flags_in_cycle.add("elbow_swing")

    if session.state == "DOWN":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle < CURL_DOWN_ANGLE - STATE_HYSTERESIS_DEG:
            session.state = "MOVING_UP"
            session.reset_cycle(elbow_angle)
            if "elbow_swing" not in session.error_flags_in_cycle:
                feedback = "Sali controllando il movimento."

    elif session.state == "MOVING_UP":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle <= CURL_UP_ANGLE:
            session.state = "UP"
            session.reached_peak = True
            if "elbow_swing" not in session.error_flags_in_cycle:
                feedback = "Picco raggiunto! Ora scendi lentamente."
        elif elbow_angle > session.cycle_min_angle + 15.0 and session.cycle_min_angle < CURL_PARTIAL_PEAK_MAX:
            if (
                CURL_PARTIAL_PEAK_MIN <= session.cycle_min_angle <= CURL_PARTIAL_PEAK_MAX
                and "incomplete_rom" not in session.error_flags_in_cycle
            ):
                session.errors += 1
                session.error_flags_in_cycle.add("incomplete_rom")
                highlights[1] = HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="error", label="incomplete_rom")
                feedback = "Flessione incompleta: porta l'avambraccio più in alto."
            session.state = "MOVING_DOWN"
            session.cycle_max_angle = elbow_angle

    elif session.state == "UP":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle > CURL_UP_ANGLE + STATE_HYSTERESIS_DEG:
            session.state = "MOVING_DOWN"
            session.cycle_max_angle = elbow_angle
            if "elbow_swing" not in session.error_flags_in_cycle:
                feedback = "Estendi gradualmente il braccio."

    elif session.state == "MOVING_DOWN":
        session.cycle_max_angle = max(session.cycle_max_angle, elbow_angle)
        if elbow_angle >= CURL_DOWN_ANGLE:
            if session.reached_peak:
                session.reps += 1
                feedback = (
                    f"Ripetizione {session.reps} completata (correggi la tecnica)."
                    if session.error_flags_in_cycle
                    else f"Ripetizione {session.reps} perfetta!"
                )
            elif "incomplete_rom" in session.error_flags_in_cycle:
                feedback = "Ripetizione non valida: completa tutta la flessione."
            session.state = "DOWN"
            session.reset_cycle(elbow_angle)
        elif (
            elbow_angle < session.cycle_max_angle - 18.0
            and session.cycle_max_angle < CURL_DOWN_ANGLE - STATE_HYSTERESIS_DEG
        ):
            if "partial_extension" not in session.error_flags_in_cycle:
                session.errors += 1
                session.error_flags_in_cycle.add("partial_extension")
                highlights[1] = HighlightSegment(
                    start_idx=elbow_i, end_idx=wrist_i, severity="warning", label="partial_extension"
                )
                feedback = "Estendi completamente il braccio prima della prossima ripetizione."
            session.state = "MOVING_UP"
            session.cycle_min_angle = elbow_angle
            session.reached_peak = False

    session.last_feedback = feedback
    return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)


def _update_squat(
    session: SessionState,
    landmarks: list[Landmark],
    min_vis: float,
) -> AnalysisOutput:
    lm_map = _landmark_map(landmarks)
    left_idx = (LEFT_SHOULDER, LEFT_HIP, LEFT_KNEE, LEFT_ANKLE)
    right_idx = (RIGHT_SHOULDER, RIGHT_HIP, RIGHT_KNEE, RIGHT_ANKLE)
    side, visibility = _select_best_side(landmarks, left_idx, right_idx)
    shoulder_i, hip_i, knee_i, ankle_i = left_idx if side == "left" else right_idx

    if visibility < min_vis:
        session.low_vis_frames += 1
        return AnalysisOutput(
            reps=session.reps,
            errors=session.errors,
            feedback="Inquadra tutto il corpo (spalle, anche, ginocchia, caviglie).",
            highlight_segments=[
                HighlightSegment(start_idx=hip_i, end_idx=knee_i, severity="warning", label="low_visibility"),
                HighlightSegment(start_idx=knee_i, end_idx=ankle_i, severity="warning", label="low_visibility"),
            ],
            state=session.state,
        )

    session.low_vis_frames = 0
    shoulder, hip, knee, ankle = lm_map[shoulder_i], lm_map[hip_i], lm_map[knee_i], lm_map[ankle_i]
    knee_angle = calculate_angle(hip, knee, ankle)
    torso_lean = calculate_vertical_inclination(shoulder, hip)
    if knee_angle is None:
        return AnalysisOutput(session.reps, session.errors, "Angolo del ginocchio non disponibile.", [], session.state)

    highlights = [
        HighlightSegment(start_idx=shoulder_i, end_idx=hip_i, severity="info", label="torso"),
        HighlightSegment(start_idx=hip_i, end_idx=knee_i, severity="info", label="thigh"),
        HighlightSegment(start_idx=knee_i, end_idx=ankle_i, severity="info", label="shin"),
    ]
    feedback = session.last_feedback or "Pronto: posizione eretta per iniziare lo squat."

    if session.state == "IDLE":
        if knee_angle >= SQUAT_STANDING_ANGLE:
            session.state = "STANDING"
            session.reset_cycle(knee_angle)
            feedback = "Posizione iniziale corretta. Inizia la discesa."
        else:
            feedback = "Stai dritto per calibrare lo squat."
        session.last_feedback = feedback
        return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)

    if (
        torso_lean is not None
        and torso_lean > SQUAT_MAX_TORSO_LEAN_DEG
        and session.state in ("DESCENDING", "BOTTOM", "ASCENDING")
    ):
        highlights[0] = HighlightSegment(
            start_idx=shoulder_i, end_idx=hip_i, severity="error", label="excessive_forward_lean"
        )
        feedback = "Schiena dritta: non inclinarti troppo in avanti."
        if "excessive_forward_lean" not in session.error_flags_in_cycle:
            session.errors += 1
            session.error_flags_in_cycle.add("excessive_forward_lean")

    both_visible = min_visibility(landmarks, (LEFT_KNEE, RIGHT_KNEE, LEFT_ANKLE, RIGHT_ANKLE)) >= min_vis
    if both_visible and session.state in ("DESCENDING", "BOTTOM", "ASCENDING"):
        ankle_width = abs(lm_map[LEFT_ANKLE].x - lm_map[RIGHT_ANKLE].x)
        knee_width = abs(lm_map[LEFT_KNEE].x - lm_map[RIGHT_KNEE].x)
        if ankle_width > 0.08 and (knee_width / ankle_width) < SQUAT_KNEE_VALGUS_RATIO:
            highlights.append(
                HighlightSegment(start_idx=LEFT_KNEE, end_idx=RIGHT_KNEE, severity="error", label="knee_valgus")
            )
            feedback = "Spingi le ginocchia verso l'esterno (evita il valgismo)."
            if "knee_valgus" not in session.error_flags_in_cycle:
                session.errors += 1
                session.error_flags_in_cycle.add("knee_valgus")

    if session.state == "STANDING":
        session.cycle_min_angle = min(session.cycle_min_angle, knee_angle)
        if knee_angle < SQUAT_STANDING_ANGLE - STATE_HYSTERESIS_DEG:
            session.state = "DESCENDING"
            session.reset_cycle(knee_angle)
            if not session.error_flags_in_cycle:
                feedback = "Scendi controllando ginocchia e schiena."

    elif session.state == "DESCENDING":
        session.cycle_min_angle = min(session.cycle_min_angle, knee_angle)
        if knee_angle <= SQUAT_BOTTOM_ANGLE:
            session.state = "BOTTOM"
            session.reached_peak = True
            if not session.error_flags_in_cycle:
                feedback = "Ottima profondità! Spingi per risalire."
        elif knee_angle > session.cycle_min_angle + 12.0 and session.cycle_min_angle < SQUAT_SHALLOW_MAX:
            if (
                SQUAT_SHALLOW_MIN <= session.cycle_min_angle <= SQUAT_SHALLOW_MAX
                and "shallow_squat" not in session.error_flags_in_cycle
            ):
                session.errors += 1
                session.error_flags_in_cycle.add("shallow_squat")
                highlights[1] = HighlightSegment(
                    start_idx=hip_i, end_idx=knee_i, severity="error", label="shallow_squat"
                )
                feedback = "Squat poco profondo: scendi di più."
            session.state = "ASCENDING"
            session.cycle_max_angle = knee_angle

    elif session.state == "BOTTOM":
        session.cycle_min_angle = min(session.cycle_min_angle, knee_angle)
        if knee_angle > SQUAT_BOTTOM_ANGLE + STATE_HYSTERESIS_DEG:
            session.state = "ASCENDING"
            session.cycle_max_angle = knee_angle
            if not session.error_flags_in_cycle:
                feedback = "Risali mantenendo la schiena neutra."

    elif session.state == "ASCENDING":
        session.cycle_max_angle = max(session.cycle_max_angle, knee_angle)
        if knee_angle >= SQUAT_STANDING_ANGLE:
            if session.reached_peak:
                session.reps += 1
                feedback = (
                    f"Squat {session.reps} completato (controlla la postura)."
                    if session.error_flags_in_cycle
                    else f"Squat {session.reps} perfetto!"
                )
            elif "shallow_squat" in session.error_flags_in_cycle:
                feedback = "Ripetizione non valida: raggiungi una profondità sufficiente."
            session.state = "STANDING"
            session.reset_cycle(knee_angle)
        elif knee_angle < session.cycle_max_angle - 15.0 and session.cycle_max_angle < SQUAT_STANDING_ANGLE:
            session.state = "DESCENDING"
            session.cycle_min_angle = knee_angle
            session.reached_peak = False

    session.last_feedback = feedback
    return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)


def _update_pushup(
    session: SessionState,
    landmarks: list[Landmark],
    min_vis: float,
) -> AnalysisOutput:
    lm_map = _landmark_map(landmarks)
    left_idx = (LEFT_SHOULDER, LEFT_ELBOW, LEFT_WRIST, LEFT_HIP, LEFT_ANKLE)
    right_idx = (RIGHT_SHOULDER, RIGHT_ELBOW, RIGHT_WRIST, RIGHT_HIP, RIGHT_ANKLE)
    side, visibility = _select_best_side(landmarks, left_idx, right_idx)
    shoulder_i, elbow_i, wrist_i, hip_i, ankle_i = left_idx if side == "left" else right_idx

    if visibility < min_vis:
        session.low_vis_frames += 1
        return AnalysisOutput(
            reps=session.reps,
            errors=session.errors,
            feedback="Inquadra di lato spalle, gomiti, polsi, anche e caviglie.",
            highlight_segments=[
                HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="warning", label="low_visibility"),
                HighlightSegment(start_idx=shoulder_i, end_idx=hip_i, severity="warning", label="low_visibility"),
            ],
            state=session.state,
        )

    session.low_vis_frames = 0
    shoulder = lm_map[shoulder_i]
    elbow = lm_map[elbow_i]
    wrist = lm_map[wrist_i]
    hip = lm_map[hip_i]
    ankle = lm_map[ankle_i]

    elbow_angle = calculate_angle(shoulder, elbow, wrist)
    body_line_angle = calculate_angle(shoulder, hip, ankle)
    if elbow_angle is None:
        return AnalysisOutput(session.reps, session.errors, "Angolo del gomito non disponibile.", [], session.state)

    highlights = [
        HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="info", label="upper_arm"),
        HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="info", label="forearm"),
        HighlightSegment(start_idx=shoulder_i, end_idx=hip_i, severity="info", label="torso"),
        HighlightSegment(start_idx=hip_i, end_idx=ankle_i, severity="info", label="legs"),
    ]
    feedback = session.last_feedback or "Pronto: posizione plank per iniziare i piegamenti."

    if session.state == "IDLE":
        if elbow_angle >= PUSHUP_UP_ANGLE:
            session.state = "UP"
            session.reset_cycle(elbow_angle)
            feedback = "Ottima posizione plank. Inizia la discesa."
        else:
            feedback = "Estendi le braccia in posizione plank per calibrare."
        session.last_feedback = feedback
        return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)

    # Check hip sag / pike error during active push-up.
    if (
        body_line_angle is not None
        and body_line_angle < PUSHUP_MIN_BODY_LINE_ANGLE
        and session.state in ("DESCENDING", "BOTTOM", "ASCENDING")
    ):
        highlights[2] = HighlightSegment(start_idx=shoulder_i, end_idx=hip_i, severity="error", label="hip_alignment")
        highlights[3] = HighlightSegment(start_idx=hip_i, end_idx=ankle_i, severity="error", label="hip_alignment")
        feedback = "Mantieni il corpo allineato (evita di abbassare o alzare i fianchi)."
        if "hip_alignment" not in session.error_flags_in_cycle:
            session.errors += 1
            session.error_flags_in_cycle.add("hip_alignment")

    if session.state == "UP":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle < PUSHUP_UP_ANGLE - STATE_HYSTERESIS_DEG:
            session.state = "DESCENDING"
            session.reset_cycle(elbow_angle)
            if not session.error_flags_in_cycle:
                feedback = "Scendi controllando il petto verso il pavimento."

    elif session.state == "DESCENDING":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle <= PUSHUP_DOWN_ANGLE:
            session.state = "BOTTOM"
            session.reached_peak = True
            if not session.error_flags_in_cycle:
                feedback = "Ottima profondità! Spingi per risalire."
        elif elbow_angle > session.cycle_min_angle + 12.0 and session.cycle_min_angle < PUSHUP_SHALLOW_MAX:
            if (
                PUSHUP_SHALLOW_MIN <= session.cycle_min_angle <= PUSHUP_SHALLOW_MAX
                and "shallow_pushup" not in session.error_flags_in_cycle
            ):
                session.errors += 1
                session.error_flags_in_cycle.add("shallow_pushup")
                highlights[0] = HighlightSegment(
                    start_idx=shoulder_i, end_idx=elbow_i, severity="error", label="shallow_pushup"
                )
                feedback = "Piegamento poco profondo: scendi di più."
            session.state = "ASCENDING"
            session.cycle_max_angle = elbow_angle

    elif session.state == "BOTTOM":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle > PUSHUP_DOWN_ANGLE + STATE_HYSTERESIS_DEG:
            session.state = "ASCENDING"
            session.cycle_max_angle = elbow_angle
            if not session.error_flags_in_cycle:
                feedback = "Risali distendendo completamente le braccia."

    elif session.state == "ASCENDING":
        session.cycle_max_angle = max(session.cycle_max_angle, elbow_angle)
        if elbow_angle >= PUSHUP_UP_ANGLE:
            if session.reached_peak:
                session.reps += 1
                feedback = (
                    f"Piegamento {session.reps} completato (controlla l'allineamento)."
                    if session.error_flags_in_cycle
                    else f"Piegamento {session.reps} perfetto!"
                )
            elif "shallow_pushup" in session.error_flags_in_cycle:
                feedback = "Ripetizione non valida: completa la discesa."
            session.state = "UP"
            session.reset_cycle(elbow_angle)
        elif elbow_angle < session.cycle_max_angle - 15.0 and session.cycle_max_angle < PUSHUP_UP_ANGLE:
            session.state = "DESCENDING"
            session.cycle_min_angle = elbow_angle
            session.reached_peak = False

    session.last_feedback = feedback
    return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)


def _update_pullup(
    session: SessionState,
    landmarks: list[Landmark],
    min_vis: float,
) -> AnalysisOutput:
    lm_map = _landmark_map(landmarks)
    left_idx = (LEFT_SHOULDER, LEFT_ELBOW, LEFT_WRIST)
    right_idx = (RIGHT_SHOULDER, RIGHT_ELBOW, RIGHT_WRIST)
    side, visibility = _select_best_side(landmarks, left_idx, right_idx)
    shoulder_i, elbow_i, wrist_i = left_idx if side == "left" else right_idx

    highlights = [
        HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="info", label="upper_arm"),
        HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="info", label="forearm"),
    ]
    if visibility < min_vis:
        session.low_vis_frames += 1
        highlights = [
            HighlightSegment(start_idx=shoulder_i, end_idx=elbow_i, severity="warning", label="low_visibility"),
            HighlightSegment(start_idx=elbow_i, end_idx=wrist_i, severity="warning", label="low_visibility"),
        ]
        return AnalysisOutput(
            reps=session.reps,
            errors=session.errors,
            feedback="Inquadra meglio spalla, gomito e polso.",
            highlight_segments=highlights,
            state=session.state,
        )

    session.low_vis_frames = 0
    elbow_angle = calculate_angle(
        lm_map[shoulder_i],
        lm_map[elbow_i],
        lm_map[wrist_i],
    )
    if elbow_angle is None:
        return AnalysisOutput(
            session.reps,
            session.errors,
            "Angolo del gomito non disponibile.",
            highlights,
            session.state,
        )

    feedback = session.last_feedback or "Pronto: appenditi alla sbarra con le braccia distese."
    if session.state == "IDLE":
        if elbow_angle >= PULLUP_HANG_ANGLE:
            session.state = "HANGING"
            session.reset_cycle(elbow_angle)
            feedback = "Posizione appesa corretta. Inizia la trazione."
        else:
            feedback = "Distendi le braccia e assumi la posizione appesa."
        session.last_feedback = feedback
        return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)

    if session.state == "HANGING":
        if elbow_angle < PULLUP_HANG_ANGLE - STATE_HYSTERESIS_DEG:
            session.state = "PULLING"
            session.reset_cycle(elbow_angle)
            feedback = "Tira verso l'alto flettendo il gomito."

    elif session.state == "PULLING":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle <= PULLUP_TOP_ANGLE:
            session.state = "TOP"
            session.reached_peak = True
            feedback = "Flessione sufficiente. Scendi controllando il movimento."
        elif (
            elbow_angle > session.cycle_min_angle + 15.0
            and session.cycle_min_angle < PULLUP_HANG_ANGLE - STATE_HYSTERESIS_DEG
        ):
            session.state = "LOWERING"
            session.cycle_max_angle = elbow_angle
            feedback = "Ritorna alla posizione appesa."

    elif session.state == "TOP":
        session.cycle_min_angle = min(session.cycle_min_angle, elbow_angle)
        if elbow_angle > PULLUP_TOP_ANGLE + STATE_HYSTERESIS_DEG:
            session.state = "LOWERING"
            session.cycle_max_angle = elbow_angle
            feedback = "Scendi fino a distendere le braccia."

    elif session.state == "LOWERING":
        session.cycle_max_angle = max(session.cycle_max_angle, elbow_angle)
        if elbow_angle >= PULLUP_HANG_ANGLE:
            if session.reached_peak:
                session.reps += 1
                feedback = f"Trazione {session.reps} completata!"
            session.state = "HANGING"
            session.reset_cycle(elbow_angle)
        elif elbow_angle < session.cycle_max_angle - 15.0:
            session.state = "PULLING"
            session.cycle_min_angle = elbow_angle

    session.last_feedback = feedback
    return AnalysisOutput(session.reps, session.errors, feedback, highlights, session.state)


class SessionManager:
    """Thread-safe registry isolating FSM state per session_id with TTL eviction."""

    def __init__(
        self,
        min_visibility_threshold: float = MIN_VISIBILITY_DEFAULT,
        session_ttl_s: float = 1800.0,
    ) -> None:
        self.min_visibility_threshold = min_visibility_threshold
        self.session_ttl_s = session_ttl_s
        self._lock = threading.Lock()
        self._sessions: dict[str, SessionState] = {}

    @property
    def active_sessions(self) -> int:
        with self._lock:
            self._evict_stale_locked(time.monotonic())
            return len(self._sessions)

    def analyze(
        self,
        session_id: str,
        exercise: str,
        landmarks: list[Landmark],
    ) -> AnalysisOutput:
        canonical = normalize_exercise(exercise)
        now = time.monotonic()

        with self._lock:
            self._evict_stale_locked(now)
            session = self._sessions.get(session_id)
            if session is None:
                session = SessionState(session_id=session_id, exercise=canonical, last_seen=now)
                self._sessions[session_id] = session
            elif session.exercise != canonical:
                session.reset_all(canonical)

            session.last_seen = now

            if not landmarks:
                return AnalysisOutput(
                    reps=session.reps,
                    errors=session.errors,
                    feedback="Corpo non rilevato nel frame.",
                    highlight_segments=[],
                    state=session.state,
                )

            if canonical == "squats":
                return _update_squat(session, landmarks, self.min_visibility_threshold)
            if canonical == "curl":
                return _update_curl(session, landmarks, self.min_visibility_threshold)
            if canonical == "pull_ups":
                return _update_pullup(session, landmarks, self.min_visibility_threshold)
            return _update_pushup(session, landmarks, self.min_visibility_threshold)

    def reset_session(self, session_id: str) -> bool:
        with self._lock:
            return self._sessions.pop(session_id, None) is not None

    def clear_all(self) -> None:
        with self._lock:
            self._sessions.clear()

    def _evict_stale_locked(self, now: float) -> None:
        expired = [sid for sid, st in self._sessions.items() if now - st.last_seen > self.session_ttl_s]
        for sid in expired:
            del self._sessions[sid]
