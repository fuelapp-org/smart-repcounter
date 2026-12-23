"""FastAPI WebSocket-first worker for Smart Rep Counter (Edge Docker & Cloud Run)."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import tempfile
import time
import uuid
from contextlib import asynccontextmanager
from typing import Any, Optional

from fastapi import FastAPI, File, Form, Header, HTTPException, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from pydantic import ValidationError

from .firebase_service import save_workout_summary, verify_user_token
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
    SummaryWsMessage,
    UnsupportedExerciseError,
    normalize_exercise,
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

    async def _handle_pose_ws(websocket: WebSocket) -> None:
        """Primary real-time WebSocket endpoint with optional JWT start/stop summary flow."""
        await websocket.accept()
        state = websocket.app.state
        logger.info("[WS] Client connesso: %s (mode=%s)", websocket.client, state.mode_label)

        ws_uid: Optional[str] = None
        ws_exercise: str = "squats"
        ws_target: str = state.mode_label.lower()
        ws_session_id: Optional[str] = None
        ws_started_at: Optional[float] = None
        ws_reps: int = 0
        ws_errors: int = 0
        ws_error_breakdown: dict[str, int] = {}
        ws_inference_samples: list[float] = []

        def _update_session_metrics(result: ResultMessage, inference_ms: float) -> None:
            nonlocal ws_session_id, ws_reps, ws_errors
            if ws_session_id is None:
                ws_session_id = result.session_id
            ws_inference_samples.append(inference_ms)
            if result.reps > ws_reps:
                ws_reps = result.reps
            if result.errors > ws_errors:
                delta = result.errors - ws_errors
                ws_errors = result.errors
                error_labels = [
                    seg.label for seg in result.highlight_segments if seg.severity == "error" and seg.label
                ]
                if error_labels:
                    for label in error_labels:
                        ws_error_breakdown[label] = ws_error_breakdown.get(label, 0) + 1
                else:
                    ws_error_breakdown["form_error"] = ws_error_breakdown.get("form_error", 0) + delta

        try:
            while True:
                incoming = await websocket.receive()
                if incoming.get("type") == "websocket.disconnect":
                    break

                # Binary JPEG frame path (for /ws/pose binary clients)
                raw_bytes = incoming.get("bytes")
                if raw_bytes is not None:
                    if len(raw_bytes) > MAX_IMAGE_BYTES:
                        await _send_ws_error(
                            websocket,
                            code="payload_too_large",
                            message=f"Immagine oltre il limite massimo ({MAX_IMAGE_BYTES} byte).",
                            mode_used=state.mode_label,
                            session_id=ws_session_id,
                        )
                        continue
                    try:
                        sid = ws_session_id or f"ws-{id(websocket)}"
                        synthetic = FrameMessage.model_construct(
                            session_id=sid,
                            user_id=ws_uid or "anonymous",
                            exercise=ws_exercise,  # type: ignore[arg-type]
                            frame_id=len(ws_inference_samples),
                            timestamp_ms=int(time.time() * 1000),
                            mode=state.mode_label,
                            format="jpeg",
                            rotation_deg=0,
                            is_mirrored=False,
                            image_b64="",
                        )
                        result, timings = await asyncio.wait_for(
                            asyncio.to_thread(
                                _process_frame_sync,
                                state.pipeline,
                                state.sessions,
                                frame=synthetic,
                                image_bytes=raw_bytes,
                                payload_bytes=len(raw_bytes),
                                mode_label=state.mode_label,
                            ),
                            timeout=ANALYSIS_TIMEOUT_S,
                        )
                        _update_session_metrics(result, timings["inference_ms"])
                        await websocket.send_json(result.model_dump(mode="json"))
                    except asyncio.TimeoutError:
                        await _send_ws_error(
                            websocket,
                            code="timeout",
                            message=f"Analisi frame oltre timeout ({ANALYSIS_TIMEOUT_S}s).",
                            mode_used=state.mode_label,
                            session_id=ws_session_id,
                        )
                    except (ImageDecodeError, PoseBackendUnavailableError) as exc:
                        await _send_ws_error(
                            websocket,
                            code="invalid_image" if isinstance(exc, ImageDecodeError) else "backend_unavailable",
                            message=str(exc),
                            mode_used=state.mode_label,
                            session_id=ws_session_id,
                        )
                    continue

                raw_text = incoming.get("text")
                if raw_text is None:
                    continue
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

                msg_action = str(data.get("action") or data.get("type") or "frame").strip().lower()
                raw_session_id = data.get("session_id")
                raw_frame_id = data.get("frame_id") if isinstance(data.get("frame_id"), int) else None

                if msg_action == "start":
                    token = str(data.get("token") or "").strip()
                    logger.info(
                        "[WS <-] start exercise=%s target=%s token_present=%s token_len=%d",
                        data.get("exercise"),
                        data.get("target"),
                        bool(token),
                        len(token),
                    )
                    uid = await asyncio.to_thread(verify_user_token, token)
                    if not uid:
                        logger.warning("[WS ->] 1008 Unauthorized (token mancante o invalido)")
                        await websocket.send_json({"type": "error", "code": "unauthorized", "message": "Unauthorized"})
                        await websocket.close(code=1008)
                        return

                    raw_ex = str(data.get("exercise") or "squats").strip().lower()
                    try:
                        from .schemas import normalize_exercise

                        ws_exercise = normalize_exercise(raw_ex)
                    except UnsupportedExerciseError as exc:
                        await _send_ws_error(
                            websocket,
                            code="unsupported_exercise",
                            message=str(exc),
                            mode_used=state.mode_label,
                        )
                        continue

                    ws_uid = uid
                    ws_target = str(data.get("target") or state.mode_label.lower()).strip().lower()
                    ws_started_at = time.monotonic()
                    ws_reps = 0
                    ws_errors = 0
                    ws_error_breakdown.clear()
                    ws_inference_samples.clear()
                    if raw_session_id:
                        ws_session_id = str(raw_session_id).strip()
                    await websocket.send_json(
                        {
                            "type": "session_ack",
                            "action": "start",
                            "session_id": ws_session_id or "",
                            "mode_used": state.mode_label,
                            "server_ts_ms": int(time.time() * 1000),
                        }
                    )
                    continue

                if msg_action == "pause":
                    logger.info("[WS <-] pause session_id=%s", raw_session_id or ws_session_id or "")
                    await websocket.send_json(
                        {
                            "type": "session_ack",
                            "action": "pause",
                            "session_id": str(raw_session_id or ws_session_id or ""),
                            "mode_used": state.mode_label,
                            "server_ts_ms": int(time.time() * 1000),
                        }
                    )
                    continue

                if msg_action == "stop":
                    logger.info(
                        "[WS <-] stop uid=%s exercise=%s reps=%d errors=%d avg_rtt_ms=%s",
                        ws_uid,
                        ws_exercise,
                        ws_reps,
                        ws_errors,
                        data.get("avg_rtt_ms"),
                    )
                    duration_sec = (
                        round(max(0.0, time.monotonic() - ws_started_at), 2)
                        if ws_started_at is not None
                        else 0.0
                    )
                    avg_inf = (
                        round(sum(ws_inference_samples) / len(ws_inference_samples), 2)
                        if ws_inference_samples
                        else 0.0
                    )
                    raw_rtt = data.get("avg_rtt_ms")
                    avg_rtt = round(float(raw_rtt), 2) if isinstance(raw_rtt, (int, float)) else 0.0

                    summary_data = {
                        "exercise": ws_exercise,
                        "reps": ws_reps,
                        "errors": ws_errors,
                        "error_breakdown": dict(ws_error_breakdown),
                        "duration_sec": duration_sec,
                        "target": ws_target,
                        "avg_inference_ms": avg_inf,
                        "avg_rtt_ms": avg_rtt,
                    }

                    saved = False
                    saved_session_id: Optional[str] = None
                    detail: Optional[str] = None

                    if not ws_uid:
                        detail = "Sessione non autenticata (token JWT non inviato)."
                    elif ws_reps <= 0:
                        detail = "Nessuna ripetizione completata."
                    else:
                        try:
                            saved_session_id = await asyncio.to_thread(
                                save_workout_summary, ws_uid, summary_data
                            )
                            saved = True
                        except Exception as exc:
                            logger.error("Errore salvataggio Firestore su stop: %s", exc)
                            detail = str(exc)

                    msg = SummaryWsMessage(
                        saved=saved,
                        session_id=saved_session_id,
                        summary=summary_data,
                        detail=detail,
                    )
                    logger.info(
                        "[WS ->] summary saved=%s session_id=%s reps=%d errors=%d detail=%s",
                        saved,
                        saved_session_id,
                        ws_reps,
                        ws_errors,
                        detail,
                    )
                    await websocket.send_json(msg.model_dump(mode="json"))

                    if ws_session_id:
                        state.sessions.reset_session(ws_session_id)
                        state.pipeline.reset_session(ws_session_id)
                    await websocket.close(code=1000)
                    return

                msg_type = msg_action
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
                    _update_session_metrics(result, timings["inference_ms"])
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

    @app.websocket("/ws/analyze")
    async def ws_analyze(websocket: WebSocket) -> None:
        """Primary real-time WebSocket endpoint defined in docs/protocol.md."""
        await _handle_pose_ws(websocket)

    @app.websocket("/ws/pose")
    async def ws_pose(websocket: WebSocket) -> None:
        """Alias WebSocket endpoint supporting JWT start/stop summary flow."""
        await _handle_pose_ws(websocket)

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

    @app.post("/api/analyze-video", tags=["video"])
    async def analyze_video(
        request: Request,
        file: UploadFile = File(...),
        exercise: str = Form(...),
        target: str = Form("edge"),
        authorization: Optional[str] = Header(default=None),
    ) -> dict[str, Any]:
        """Analyze an uploaded workout video through the shared MediaPipe + FSM pipeline."""
        logger.info(
            "[VIDEO <-] POST /api/analyze-video file=%s exercise=%s target=%s has_auth=%s",
            file.filename,
            exercise,
            target,
            bool(authorization),
        )
        if not authorization or not authorization.lower().startswith("bearer "):
            logger.warning("[VIDEO ->] 401 Authorization header mancante o invalido")
            raise HTTPException(status_code=401, detail="Missing or invalid Authorization header.")
        token = authorization.split(" ", 1)[1].strip()
        uid = await asyncio.to_thread(verify_user_token, token)
        if not uid:
            logger.warning("[VIDEO ->] 401 Token Firebase invalido o scaduto")
            raise HTTPException(status_code=401, detail="Unauthorized: invalid or expired Firebase ID token.")

        try:
            canonical_exercise = normalize_exercise(exercise)
        except UnsupportedExerciseError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

        normalized_target = target.strip().lower()
        if normalized_target not in ("edge", "cloud"):
            normalized_target = request.app.state.mode_label.lower()

        ext = os.path.splitext(file.filename or "")[1].lower()
        if ext not in (".mp4", ".mov", ".m4v", ".avi", ".webm"):
            ext = ".mp4"

        tmp_path: Optional[str] = None
        try:
            with tempfile.NamedTemporaryFile(delete=False, suffix=ext) as tmp:
                tmp_path = tmp.name
                while True:
                    chunk = await file.read(1024 * 1024)
                    if not chunk:
                        break
                    tmp.write(chunk)
        finally:
            await file.close()

        state = request.app.state

        def _run_video_analysis(path: str) -> dict[str, Any]:
            try:
                import cv2  # type: ignore[import-not-found]
            except ImportError as exc:
                raise RuntimeError("opencv-python-headless non installato.") from exc

            temp_session_id = f"vid-{uuid.uuid4().hex}"
            cap = cv2.VideoCapture(path)
            if not cap.isOpened():
                raise ValueError("Impossibile aprire il file video.")

            t_start = time.perf_counter()
            frames_analyzed = 0
            inference_samples: list[float] = []
            reps = 0
            errors = 0
            error_breakdown: dict[str, int] = {}
            error_events: list[dict[str, Any]] = []
            last_error_ts_by_label: dict[str, float] = {}
            duration_sec = 0.0

            try:
                fps = float(cap.get(cv2.CAP_PROP_FPS) or 0.0)
                if fps <= 0 or fps > 240:
                    fps = 30.0
                frame_count = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
                orig_w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH) or 0)
                orig_h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT) or 0)
                duration_sec = round(frame_count / fps, 2) if frame_count > 0 else 0.0

                # Campiona a ~15 fps e ridimensiona a max 640px per velocizzare l'analisi (2x-6x piu rapido).
                target_fps = 15.0
                frame_step = max(1, int(round(fps / target_fps)))
                max_side = 640
                logger.info(
                    "[VIDEO] Start %dx%d fps=%.1f total_frames=%d dur=%.1fs step=%d",
                    orig_w,
                    orig_h,
                    fps,
                    frame_count,
                    duration_sec,
                    frame_step,
                )

                frame_idx = 0
                while True:
                    ok, frame_bgr = cap.read()
                    if not ok:
                        break
                    cur_idx = frame_idx
                    frame_idx += 1
                    if cur_idx % frame_step != 0:
                        continue

                    h, w = frame_bgr.shape[:2]
                    long_side = max(h, w)
                    if long_side > max_side:
                        scale = max_side / float(long_side)
                        frame_bgr = cv2.resize(
                            frame_bgr,
                            (max(1, int(w * scale)), max(1, int(h * scale))),
                            interpolation=cv2.INTER_AREA,
                        )

                    time_sec = round(cur_idx / fps, 1)

                    t_inf = time.perf_counter()
                    landmarks, _ = state.pipeline.estimate_pose_from_bgr(temp_session_id, frame_bgr)
                    output = state.sessions.analyze(temp_session_id, canonical_exercise, landmarks)
                    inf_ms = (time.perf_counter() - t_inf) * 1000.0

                    frames_analyzed += 1
                    inference_samples.append(inf_ms)

                    if frames_analyzed % 30 == 0:
                        logger.info(
                            "[VIDEO] progress analyzed=%d raw=%d/%d reps=%d errors=%d elapsed=%.1fs",
                            frames_analyzed,
                            cur_idx + 1,
                            frame_count,
                            reps,
                            errors,
                            time.perf_counter() - t_start,
                        )

                    if output.reps > reps:
                        reps = output.reps
                    if output.errors > errors:
                        delta = output.errors - errors
                        errors = output.errors
                        err_labels = [
                            seg.label
                            for seg in output.highlight_segments
                            if seg.severity == "error" and seg.label
                        ]
                        if err_labels:
                            for label in err_labels:
                                error_breakdown[label] = error_breakdown.get(label, 0) + 1
                                prev_t = last_error_ts_by_label.get(label, -999.0)
                                if time_sec - prev_t >= 1.5:
                                    error_events.append({"time_sec": time_sec, "error": label})
                                    last_error_ts_by_label[label] = time_sec
                        else:
                            error_breakdown["form_error"] = error_breakdown.get("form_error", 0) + delta
                            prev_t = last_error_ts_by_label.get("form_error", -999.0)
                            if time_sec - prev_t >= 1.5:
                                error_events.append({"time_sec": time_sec, "error": "form_error"})
                                last_error_ts_by_label["form_error"] = time_sec

                if duration_sec <= 0.0 and frame_idx > 0:
                    duration_sec = round(frame_idx / fps, 2)
            finally:
                cap.release()
                state.sessions.reset_session(temp_session_id)
                state.pipeline.reset_session(temp_session_id)

            processing_time_sec = round(time.perf_counter() - t_start, 2)
            avg_inf = (
                round(sum(inference_samples) / len(inference_samples), 2)
                if inference_samples
                else 0.0
            )

            summary: dict[str, Any] = {
                "exercise": canonical_exercise,
                "reps": reps,
                "errors": errors,
                "error_breakdown": error_breakdown,
                "duration_sec": int(round(duration_sec)),
                "target": normalized_target,
                "avg_inference_ms": avg_inf,
                "source": "video_upload",
            }
            return {
                "processing_time_sec": processing_time_sec,
                "frames_analyzed": frames_analyzed,
                "summary": summary,
                "error_events": error_events,
            }

        try:
            analysis = await asyncio.to_thread(_run_video_analysis, tmp_path)  # type: ignore[arg-type]
        except ValueError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        except (RuntimeError, PoseBackendUnavailableError) as exc:
            raise HTTPException(status_code=503, detail=str(exc)) from exc
        finally:
            if tmp_path and os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError:
                    pass

        saved = False
        session_id: Optional[str] = None
        detail: Optional[str] = None
        summary = analysis["summary"]

        if summary["reps"] > 0:
            try:
                session_id = await asyncio.to_thread(save_workout_summary, uid, summary)
                saved = True
            except Exception as exc:
                logger.error("Errore salvataggio Firestore da analyze-video: %s", exc)
                detail = str(exc)
        else:
            detail = "Nessuna ripetizione rilevata nel video."

        logger.info(
            "[VIDEO ->] saved=%s session_id=%s exercise=%s reps=%d errors=%d "
            "frames=%d proc_s=%.2f avg_inf_ms=%.1f error_events=%d detail=%s",
            saved,
            session_id,
            summary["exercise"],
            summary["reps"],
            summary["errors"],
            analysis["frames_analyzed"],
            analysis["processing_time_sec"],
            summary["avg_inference_ms"],
            len(analysis["error_events"]),
            detail,
        )
        return {
            "saved": saved,
            "session_id": session_id,
            "processing_time_sec": analysis["processing_time_sec"],
            "frames_analyzed": analysis["frames_analyzed"],
            "summary": summary,
            "error_events": analysis["error_events"],
            "detail": detail,
        }

    return app


app = create_app()