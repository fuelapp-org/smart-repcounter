"""FastAPI WebSocket-first worker for Smart Rep Counter (Edge Docker & Cloud Run)."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from contextlib import asynccontextmanager
from typing import Optional

from fastapi import FastAPI, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from pydantic import ValidationError

from .firebase_sync import FirebaseSync
from .fsm_exercises import SessionManager
from .metrics import BenchmarkCsvLogger, build_optional_csv_logger, compute_payload_bytes, measure_inference
from .pose_pipeline import (
    ImageDecodeError,
    PoseBackendUnavailableError,
    PosePipeline,
    decode_base64_image,
)
from .schemas import (
    ErrorCodeType,
    ErrorMessage,
    FrameMessage,
    HealthResponse,
    NodeModeType,
    PongMessage,
    ResetOkMessage,
    ResultMessage,
    Summary,
    SummaryResponse,
    UnsupportedExerciseError,
)

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO").upper(),
    format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
)
logger = logging.getLogger("smart_repcounter.api")

APP_VERSION = "1.0.0"
CLIENT_LANDMARK_IDS = frozenset((11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28))


def _load_mode_label() -> NodeModeType:
    raw = os.getenv("MODE_LABEL", "EDGE").strip().upper()
    if raw not in ("EDGE", "CLOUD"):
        logger.warning("Invalid MODE_LABEL='%s', defaulting to 'EDGE'.", raw)
        return "EDGE"
    return raw  # type: ignore[return-value]


def _load_cors_origins() -> list[str]:
    raw = os.getenv("CORS_ORIGINS", "*").strip()
    if raw == "*":
        return ["*"]
    return [origin.strip() for origin in raw.split(",") if origin.strip()]


def _estimated_b64_decoded_bytes(image_b64: str) -> int:
    raw = image_b64.strip()
    if "," in raw:
        raw = raw.split(",", 1)[1]
    pad = raw.count("=", -2)
    return max(0, (len(raw) * 3) // 4 - pad)


ANALYSIS_TIMEOUT_S: float = float(os.getenv("ANALYSIS_TIMEOUT_S", "5.0"))
MAX_IMAGE_BYTES: int = int(os.getenv("MAX_IMAGE_BYTES", str(5 * 1024 * 1024)))
SESSION_TTL_S: float = float(os.getenv("SESSION_TTL_S", "1800.0"))


def _process_frame_sync(
    pipeline: PosePipeline,
    sessions: SessionManager,
    *,
    frame: FrameMessage,
    image_bytes: bytes,
    payload_bytes: int,
    mode_label: NodeModeType,
) -> tuple[ResultMessage, dict[str, float]]:
    with measure_inference() as timer:
        landmarks, decode_ms, pose_ms = pipeline.estimate_pose_from_bytes_timed(
            frame.session_id,
            image_bytes,
            rotation_deg=frame.rotation_deg,
            is_mirrored=frame.is_mirrored,
        )
        t_fsm = time.perf_counter()
        output = sessions.analyze(frame.session_id, frame.exercise, landmarks)
        fsm_ms = round((time.perf_counter() - t_fsm) * 1000.0, 2)

    pose_detected = len(landmarks) > 0

    result = ResultMessage(
        session_id=frame.session_id,
        frame_id=frame.frame_id,
        mode_used=mode_label,
        client_ts_ms=frame.timestamp_ms,
        inference_ms=timer.elapsed_ms,
        payload_bytes=payload_bytes,
        pose_detected=pose_detected,
        landmarks=[landmark for landmark in landmarks if landmark.id in CLIENT_LANDMARK_IDS],
        highlight_segments=output.highlight_segments,
        reps=output.reps,
        errors=output.errors,
        state=output.state,
        feedback=output.feedback,
    )
    timings = {
        "inference_ms": timer.elapsed_ms,
        "decode_ms": decode_ms,
        "pose_ms": pose_ms,
        "fsm_ms": fsm_ms,
    }
    return result, timings


async def _send_ws_error(
    websocket: WebSocket,
    *,
    code: ErrorCodeType,
    message: str,
    mode_used: NodeModeType,
    session_id: Optional[str] = None,
    frame_id: Optional[int] = None,
) -> None:
    err = ErrorMessage(
        code=code,
        message=message,
        session_id=session_id,
        frame_id=frame_id,
        mode_used=mode_used,
    )
    await websocket.send_json(err.model_dump(mode="json"))


def create_app() -> FastAPI:
    @asynccontextmanager
    async def lifespan(app: FastAPI):
        app.state.mode_label = _load_mode_label()
        app.state.pipeline = PosePipeline(session_ttl_s=SESSION_TTL_S)
        app.state.sessions = SessionManager(
            min_visibility_threshold=app.state.pipeline.min_visibility_threshold,
            session_ttl_s=SESSION_TTL_S,
        )
        app.state.firebase = FirebaseSync()
        app.state.csv_logger: Optional[BenchmarkCsvLogger] = build_optional_csv_logger()
        logger.info(
            "Smart Rep Counter API started (mode=%s, pose_ready=%s, firebase=%s, timeout=%.1fs)",
            app.state.mode_label,
            app.state.pipeline.pose_ready,
            app.state.firebase.enabled,
            ANALYSIS_TIMEOUT_S,
        )
        yield
        app.state.pipeline.close()
        app.state.sessions.clear_all()
        logger.info("Smart Rep Counter API stopped cleanly.")

    app = FastAPI(
        title="Smart Rep Counter - Vision/ML Worker API",
        version=APP_VERSION,
        description=(
            "Symmetric Edge/Cloud WebSocket worker implementing docs/protocol.md "
            "(pose estimation, squats/curl/push_ups FSM, metrics, summary-only Firebase sync)."
        ),
        lifespan=lifespan,
    )

    cors_origins = _load_cors_origins()
    app.add_middleware(
        CORSMiddleware,
        allow_origins=cors_origins,
        allow_credentials=(cors_origins != ["*"]),
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.get("/health", response_model=HealthResponse, tags=["system"])
    async def health(request: Request) -> HealthResponse:
        state = request.app.state
        return HealthResponse(
            status="ok",
            mode_label=state.mode_label,
            pose_ready=state.pipeline.pose_ready,
            firebase_enabled=state.firebase.enabled,
            firebase_backend=state.firebase.backend,
            active_sessions=state.sessions.active_sessions,
            version=APP_VERSION,
        )

    @app.websocket("/ws/analyze")
    async def ws_analyze(websocket: WebSocket) -> None:
        """Primary real-time WebSocket endpoint defined in docs/protocol.md."""
        await websocket.accept()
        state = websocket.app.state
        try:
            while True:
                raw_text = await websocket.receive_text()
                payload_bytes = compute_payload_bytes(raw_text)

                try:
                    data = json.loads(raw_text)
                except ValueError as exc:
                    await _send_ws_error(
                        websocket,
                        code="validation_error",
                        message=f"JSON non valido: {exc}",
                        mode_used=state.mode_label,
                    )
                    continue

                if not isinstance(data, dict):
                    await _send_ws_error(
                        websocket,
                        code="validation_error",
                        message="Il messaggio deve essere un oggetto JSON.",
                        mode_used=state.mode_label,
                    )
                    continue

                msg_type = str(data.get("type", "frame")).strip().lower()
                raw_session_id = data.get("session_id")
                raw_frame_id = data.get("frame_id") if isinstance(data.get("frame_id"), int) else None

                if msg_type == "ping":
                    client_ts = data.get("timestamp_ms") if isinstance(data.get("timestamp_ms"), int) else None
                    pong = PongMessage(
                        mode_used=state.mode_label,
                        client_ts_ms=client_ts,
                        server_ts_ms=int(time.time() * 1000),
                    )
                    await websocket.send_json(pong.model_dump(mode="json"))
                    continue

                if msg_type == "reset":
                    sid = str(raw_session_id or "").strip()
                    if not sid:
                        await _send_ws_error(
                            websocket,
                            code="validation_error",
                            message="Campo 'session_id' obbligatorio per 'reset'.",
                            mode_used=state.mode_label,
                        )
                        continue
                    state.sessions.reset_session(sid)
                    state.pipeline.reset_session(sid)
                    await websocket.send_json(ResetOkMessage(session_id=sid).model_dump(mode="json"))
                    continue

                if msg_type != "frame":
                    await _send_ws_error(
                        websocket,
                        code="validation_error",
                        message=f"Tipo messaggio non supportato: '{msg_type}'.",
                        mode_used=state.mode_label,
                        session_id=str(raw_session_id) if raw_session_id else None,
                        frame_id=raw_frame_id,
                    )
                    continue

                try:
                    frame = FrameMessage.model_validate(data)
                except UnsupportedExerciseError as exc:
                    await _send_ws_error(
                        websocket,
                        code="unsupported_exercise",
                        message=str(exc),
                        mode_used=state.mode_label,
                        session_id=str(raw_session_id) if raw_session_id else None,
                        frame_id=raw_frame_id,
                    )
                    continue
                except ValidationError as exc:
                    is_exercise_err = any(
                        err.get("loc") == ("exercise",) and "Unsupported exercise" in str(err.get("msg", ""))
                        for err in exc.errors()
                    )
                    await _send_ws_error(
                        websocket,
                        code="unsupported_exercise" if is_exercise_err else "validation_error",
                        message=exc.errors()[0].get("msg", "Errore di validazione payload."),
                        mode_used=state.mode_label,
                        session_id=str(raw_session_id) if raw_session_id else None,
                        frame_id=raw_frame_id,
                    )
                    continue

                if _estimated_b64_decoded_bytes(frame.image_b64) > MAX_IMAGE_BYTES:
                    await _send_ws_error(
                        websocket,
                        code="payload_too_large",
                        message=f"Immagine oltre il limite massimo ({MAX_IMAGE_BYTES} byte).",
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
                    continue

                try:
                    image_bytes = decode_base64_image(frame.image_b64)
                except ImageDecodeError as exc:
                    await _send_ws_error(
                        websocket,
                        code="invalid_image",
                        message=str(exc),
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
                    continue

                if len(image_bytes) > MAX_IMAGE_BYTES:
                    await _send_ws_error(
                        websocket,
                        code="payload_too_large",
                        message=f"Immagine oltre il limite massimo ({MAX_IMAGE_BYTES} byte).",
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
                    continue

                try:
                    result, timings = await asyncio.wait_for(
                        asyncio.to_thread(
                            _process_frame_sync,
                            state.pipeline,
                            state.sessions,
                            frame=frame,
                            image_bytes=image_bytes,
                            payload_bytes=payload_bytes,
                            mode_label=state.mode_label,
                        ),
                        timeout=ANALYSIS_TIMEOUT_S,
                    )
                    result_payload = result.model_dump(mode="json")
                    tx_bytes = compute_payload_bytes(json.dumps(result_payload, separators=(",", ":")))
                    await websocket.send_json(result_payload)

                    if state.csv_logger is not None:
                        state.csv_logger.log_frame(
                            session_id=frame.session_id,
                            frame_id=frame.frame_id,
                            mode_used=state.mode_label,
                            exercise=frame.exercise,
                            inference_ms=timings["inference_ms"],
                            decode_ms=timings["decode_ms"],
                            pose_ms=timings["pose_ms"],
                            fsm_ms=timings["fsm_ms"],
                            payload_bytes=payload_bytes,
                            tx_bytes=tx_bytes,
                            pose_detected=result.pose_detected,
                            reps=result.reps,
                            errors=result.errors,
                            state=result.state,
                            feedback=result.feedback,
                        )
                except asyncio.TimeoutError:
                    await _send_ws_error(
                        websocket,
                        code="timeout",
                        message=f"Analisi frame oltre timeout ({ANALYSIS_TIMEOUT_S}s).",
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
                except ImageDecodeError as exc:
                    await _send_ws_error(
                        websocket,
                        code="invalid_image",
                        message=str(exc),
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
                except PoseBackendUnavailableError as exc:
                    await _send_ws_error(
                        websocket,
                        code="backend_unavailable",
                        message=str(exc),
                        mode_used=state.mode_label,
                        session_id=frame.session_id,
                        frame_id=frame.frame_id,
                    )
        except WebSocketDisconnect:
            logger.debug("WebSocket client disconnected.")

    @app.post("/summary", response_model=SummaryResponse, tags=["summary"])
    async def submit_summary(summary: Summary, request: Request) -> SummaryResponse:
        """Persist ONLY the aggregated workout Summary JSON to Firebase."""
        state = request.app.state
        sync_result = await asyncio.to_thread(state.firebase.save_summary, summary)
        return SummaryResponse(
            status="ok",
            session_id=summary.session_id,
            mode_used=state.mode_label,
            firebase_synced=sync_result.synced,
            firebase_backend=sync_result.backend,
            document_path=sync_result.document_path,
            detail=sync_result.detail,
        )

    @app.delete("/sessions/{session_id}", tags=["sessions"])
    async def reset_session(session_id: str, request: Request) -> dict[str, object]:
        """Clear FSM and landmark-smoothing state for a specific session_id."""
        state = request.app.state
        existed = state.sessions.reset_session(session_id)
        state.pipeline.reset_session(session_id)
        return {"status": "ok", "session_id": session_id, "cleared": existed}

    return app


app = create_app()