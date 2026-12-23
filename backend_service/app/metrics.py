"""Timing, payload sizing, and CSV logging helpers for Edge vs Cloud benchmarks."""

from __future__ import annotations

import csv
import os
import threading
import time
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterator, Optional

CSV_FIELDNAMES = (
    "timestamp_iso",
    "session_id",
    "frame_id",
    "mode_used",
    "exercise",
    "rtt_ms",
    "inference_ms",
    "decode_ms",
    "pose_ms",
    "fsm_ms",
    "payload_bytes",
    "tx_bytes",
    "pose_detected",
    "reps",
    "errors",
    "state",
    "feedback",
)


class ElapsedTimer:
    """High-resolution wall timer returning elapsed milliseconds."""

    def __init__(self) -> None:
        self._start = time.perf_counter()
        self.elapsed_ms: float = 0.0

    def stop(self) -> float:
        self.elapsed_ms = round((time.perf_counter() - self._start) * 1000.0, 2)
        return self.elapsed_ms


@contextmanager
def measure_inference() -> Iterator[ElapsedTimer]:
    """Context manager measuring pipeline inference duration in milliseconds."""
    timer = ElapsedTimer()
    try:
        yield timer
    finally:
        timer.stop()


def compute_payload_bytes(raw: bytes | bytearray | memoryview | str | None) -> int:
    """Return payload size in bytes for raw bytes or UTF-8 WebSocket text messages."""
    if raw is None:
        return 0
    if isinstance(raw, str):
        return len(raw.encode("utf-8"))
    return len(raw)


class BenchmarkCsvLogger:
    """Thread-safe CSV writer for recording per-frame benchmark metrics."""

    def __init__(self, csv_path: str | Path) -> None:
        self.path = Path(csv_path)
        self._lock = threading.Lock()
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._ensure_header()

    def _ensure_header(self) -> None:
        if not self.path.exists() or self.path.stat().st_size == 0:
            with self.path.open("w", newline="", encoding="utf-8") as fh:
                csv.DictWriter(fh, fieldnames=CSV_FIELDNAMES).writeheader()

    def log_frame(
        self,
        *,
        session_id: str,
        frame_id: int,
        mode_used: str,
        exercise: str,
        inference_ms: float,
        payload_bytes: int,
        pose_detected: bool,
        reps: int,
        errors: int,
        state: str = "IDLE",
        feedback: str = "",
        rtt_ms: Optional[float] = None,
        decode_ms: Optional[float] = None,
        pose_ms: Optional[float] = None,
        fsm_ms: Optional[float] = None,
        tx_bytes: Optional[int] = None,
    ) -> None:
        """Append a single benchmark row to the CSV log file."""
        row = {
            "timestamp_iso": datetime.now(timezone.utc).isoformat(),
            "session_id": session_id,
            "frame_id": frame_id,
            "mode_used": mode_used,
            "exercise": exercise,
            "rtt_ms": "" if rtt_ms is None else f"{rtt_ms:.2f}",
            "inference_ms": f"{inference_ms:.2f}",
            "decode_ms": "" if decode_ms is None else f"{decode_ms:.2f}",
            "pose_ms": "" if pose_ms is None else f"{pose_ms:.2f}",
            "fsm_ms": "" if fsm_ms is None else f"{fsm_ms:.2f}",
            "payload_bytes": int(payload_bytes),
            "tx_bytes": "" if tx_bytes is None else int(tx_bytes),
            "pose_detected": bool(pose_detected),
            "reps": int(reps),
            "errors": int(errors),
            "state": state,
            "feedback": feedback,
        }
        with self._lock:
            self._ensure_header()
            with self.path.open("a", newline="", encoding="utf-8") as fh:
                csv.DictWriter(fh, fieldnames=CSV_FIELDNAMES).writerow(row)


def build_optional_csv_logger() -> Optional[BenchmarkCsvLogger]:
    """Create a CSV logger if LOG_METRICS_CSV is configured in the environment."""
    csv_path = os.getenv("LOG_METRICS_CSV", "").strip()
    if not csv_path:
        return None
    return BenchmarkCsvLogger(csv_path)