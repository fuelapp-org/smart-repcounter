#!/usr/bin/env python3
"""WebSocket CLI benchmark client aligned with docs/protocol.md (Smart Rep Counter).

Supports sending JPEG/WebP frames from a single image, a directory of images, or a webcam
over WS /ws/analyze (with 1-frame-in-flight backpressure), optional ping RTT measurement,
CSV export, and posting summary-only JSON to POST /summary.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import csv
import json
import math
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterator, Optional

import httpx
import websockets

CSV_FIELDNAMES = (
    "timestamp_iso",
    "session_id",
    "frame_id",
    "mode_used",
    "exercise",
    "rtt_ms",
    "inference_ms",
    "payload_bytes",
    "pose_detected",
    "reps",
    "errors",
    "state",
    "feedback",
)

SUPPORTED_EXTENSIONS = {".jpg", ".jpeg", ".webp"}


def _percentile(values: list[float], pct: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = min(len(ordered) - 1, max(0, math.ceil((pct / 100.0) * len(ordered)) - 1))
    return ordered[idx]


def _ws_url(base_url: str) -> str:
    clean = base_url.rstrip("/")
    if clean.startswith("https://"):
        return "wss://" + clean[len("https://") :] + "/ws/analyze"
    if clean.startswith("http://"):
        return "ws://" + clean[len("http://") :] + "/ws/analyze"
    if clean.startswith("ws://") or clean.startswith("wss://"):
        return clean if clean.endswith("/ws/analyze") else clean + "/ws/analyze"
    return "ws://" + clean + "/ws/analyze"


def _http_url(base_url: str) -> str:
    clean = base_url.rstrip("/")
    if clean.startswith("wss://"):
        clean = "https://" + clean[len("wss://") :]
    elif clean.startswith("ws://"):
        clean = "http://" + clean[len("ws://") :]
    if clean.endswith("/ws/analyze"):
        clean = clean[: -len("/ws/analyze")]
    return clean


def _format_from_path(path: Path) -> str:
    return "webp" if path.suffix.lower() == ".webp" else "jpeg"


def _iter_frames(args: argparse.Namespace) -> Iterator[tuple[bytes, str]]:
    """Yield (image_bytes, format_name) from image, folder, or webcam."""
    if args.image:
        path = Path(args.image)
        if not path.is_file():
            raise FileNotFoundError(f"Immagine non trovata: {path}")
        raw = path.read_bytes()
        fmt = _format_from_path(path)
        limit = args.max_frames if args.max_frames > 0 else args.repeat
        for _ in range(limit):
            yield raw, fmt
        return

    if args.images_dir:
        folder = Path(args.images_dir)
        if not folder.is_dir():
            raise FileNotFoundError(f"Cartella immagini non trovata: {folder}")
        files = sorted(p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in SUPPORTED_EXTENSIONS)
        if not files:
            raise FileNotFoundError(f"Nessuna immagine JPEG/WebP trovata in: {folder}")
        emitted = 0
        for _ in range(args.repeat):
            for path in files:
                if args.max_frames > 0 and emitted >= args.max_frames:
                    return
                yield path.read_bytes(), _format_from_path(path)
                emitted += 1
        return

    try:
        import cv2  # type: ignore[import-not-found]
    except ImportError as exc:
        raise RuntimeError(
            "La modalità webcam richiede OpenCV (`pip install opencv-python` o `opencv-python-headless`)."
        ) from exc

    cap = cv2.VideoCapture(args.webcam_index)
    if not cap.isOpened():
        raise RuntimeError(f"Impossibile aprire la webcam index {args.webcam_index}.")
    try:
        emitted = 0
        while args.max_frames <= 0 or emitted < args.max_frames:
            ok, frame = cap.read()
            if not ok or frame is None:
                continue
            encode_ok, buf = cv2.imencode(".jpg", frame, [int(cv2.IMWRITE_JPEG_QUALITY), args.jpeg_quality])
            if not encode_ok:
                continue
            yield buf.tobytes(), "jpeg"
            emitted += 1
    finally:
        cap.release()


class CsvWriter:
    def __init__(self, path: Optional[str]) -> None:
        self.path = Path(path) if path else None
        self._fh = None
        self._writer = None
        if self.path:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            is_new = not self.path.exists() or self.path.stat().st_size == 0
            self._fh = self.path.open("a", newline="", encoding="utf-8")
            self._writer = csv.DictWriter(self._fh, fieldnames=CSV_FIELDNAMES)
            if is_new:
                self._writer.writeheader()

    def write(self, row: dict[str, object]) -> None:
        if self._writer is not None and self._fh is not None:
            self._writer.writerow(row)
            self._fh.flush()

    def close(self) -> None:
        if self._fh is not None:
            self._fh.close()
            self._fh = None


async def _run_ws(args: argparse.Namespace, session_id: str, writer: CsvWriter) -> list[dict[str, object]]:
    results: list[dict[str, object]] = []
    ws_url = _ws_url(args.url)
    frame_interval = 1.0 / args.fps if args.fps > 0 else 0.0

    async with websockets.connect(ws_url, max_size=10 * 1024 * 1024, open_timeout=args.timeout) as ws:
        if args.ping > 0:
            ping_rtts: list[float] = []
            for _ in range(args.ping):
                ts = int(time.time() * 1000)
                t0 = time.perf_counter()
                await ws.send(json.dumps({"type": "ping", "timestamp_ms": ts}))
                reply = json.loads(await asyncio.wait_for(ws.recv(), timeout=args.timeout))
                rtt = (time.perf_counter() - t0) * 1000.0
                ping_rtts.append(rtt)
                print(f"[ping] mode={reply.get('mode_used')} rtt={rtt:.2f}ms")
            print(f"[ping] avg={sum(ping_rtts) / len(ping_rtts):.2f}ms\n")

        for frame_id, (img_bytes, fmt) in enumerate(_iter_frames(args)):
            ts_ms = int(time.time() * 1000)
            payload = {
                "type": "frame",
                "session_id": session_id,
                "user_id": args.user_id,
                "exercise": args.exercise,
                "frame_id": frame_id,
                "timestamp_ms": ts_ms,
                "mode": args.mode,
                "format": fmt,
                "rotation_deg": args.rotation_deg,
                "is_mirrored": args.mirrored,
                "image_b64": base64.b64encode(img_bytes).decode("ascii"),
            }

            t0 = time.perf_counter()
            await ws.send(json.dumps(payload))
            raw_reply = await asyncio.wait_for(ws.recv(), timeout=args.timeout)
            rtt_ms = (time.perf_counter() - t0) * 1000.0
            data = json.loads(raw_reply)

            if data.get("type") == "error":
                print(f"[frame={frame_id:04d}] ERROR ({data.get('code')}): {data.get('message')}", file=sys.stderr)
                continue

            mode_used = str(data.get("mode_used", "UNKNOWN"))
            inference_ms = float(data.get("inference_ms", 0.0))
            payload_bytes = int(data.get("payload_bytes", 0))
            pose_detected = bool(data.get("pose_detected", False))
            reps = int(data.get("reps", 0))
            errors = int(data.get("errors", 0))
            state = str(data.get("state", "IDLE"))
            feedback = str(data.get("feedback", ""))

            print(
                f"[frame={frame_id:04d}] mode={mode_used:<5} rtt={rtt_ms:7.2f}ms "
                f"inf={inference_ms:6.2f}ms bytes={payload_bytes:7d} "
                f"pose={str(pose_detected):<5} reps={reps:2d} err={errors:2d} "
                f"state={state:<10} | {feedback}"
            )

            writer.write(
                {
                    "timestamp_iso": datetime.now(timezone.utc).isoformat(),
                    "session_id": session_id,
                    "frame_id": frame_id,
                    "mode_used": mode_used,
                    "exercise": args.exercise,
                    "rtt_ms": f"{rtt_ms:.2f}",
                    "inference_ms": f"{inference_ms:.2f}",
                    "payload_bytes": payload_bytes,
                    "pose_detected": pose_detected,
                    "reps": reps,
                    "errors": errors,
                    "state": state,
                    "feedback": feedback,
                }
            )
            results.append(
                {
                    "rtt_ms": rtt_ms,
                    "inference_ms": inference_ms,
                    "payload_bytes": payload_bytes,
                    "mode_used": mode_used,
                    "reps": reps,
                    "errors": errors,
                }
            )

            if frame_interval > 0:
                elapsed = time.perf_counter() - t0
                if elapsed < frame_interval:
                    await asyncio.sleep(frame_interval - elapsed)

    return results


def _build_summary(
    args: argparse.Namespace,
    session_id: str,
    results: list[dict[str, object]],
    duration_s: float,
) -> dict[str, object]:
    rtts = [float(r["rtt_ms"]) for r in results]
    mode_counts: dict[str, int] = {}
    for r in results:
        key = str(r["mode_used"])
        mode_counts[key] = mode_counts.get(key, 0) + 1
    last = results[-1] if results else {}
    return {
        "session_id": session_id,
        "user_id": args.user_id,
        "exercise": args.exercise,
        "total_reps": int(last.get("reps", 0)),
        "total_errors": int(last.get("errors", 0)),
        "duration_s": round(duration_s, 3),
        "avg_rtt_ms": round(sum(rtts) / len(rtts), 2) if rtts else 0.0,
        "mode_counts": mode_counts,
    }


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Smart Rep Counter WebSocket benchmark client")
    parser.add_argument("--url", default="http://127.0.0.1:8080", help="Backend base URL (http/https/ws/wss)")
    parser.add_argument(
        "--exercise",
        choices=("squats", "curl", "push_ups", "pull_ups"),
        default="squats",
        help="Exercise ID matching docs/protocol.md",
    )
    parser.add_argument("--mode", choices=("EDGE", "CLOUD", "AUTO"), default="AUTO", help="Requested mode")
    parser.add_argument("--session-id", default="", help="Custom session_id (auto-generated if empty)")
    parser.add_argument("--user-id", default="bench_user", help="User ID for request/summary")
    parser.add_argument("--rotation-deg", type=int, choices=(0, 90, 180, 270), default=0, help="Frame rotation")
    parser.add_argument("--mirrored", action="store_true", help="Mirror frame horizontally (front camera)")
    parser.add_argument("--ping", type=int, default=3, help="Number of ping RTT probes before streaming (0 to skip)")

    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--image", help="Path to a single JPEG/WebP image")
    source.add_argument("--images-dir", help="Path to a directory of JPEG/WebP images")
    source.add_argument("--webcam", action="store_true", help="Capture frames live from webcam")

    parser.add_argument("--webcam-index", type=int, default=0, help="OpenCV webcam device index")
    parser.add_argument("--jpeg-quality", type=int, default=80, help="JPEG quality for webcam frames (1-100)")
    parser.add_argument("--repeat", type=int, default=1, help="Number of times to repeat image/folder input")
    parser.add_argument("--max-frames", type=int, default=0, help="Max frames to send (0 = default/unlimited)")
    parser.add_argument("--fps", type=float, default=10.0, help="Target send rate in FPS (0 = unthrottled)")
    parser.add_argument("--timeout", type=float, default=15.0, help="WebSocket/HTTP timeout in seconds")
    parser.add_argument("--csv", default="", help="Optional path to export benchmark CSV")
    parser.add_argument("--send-summary", action="store_true", help="POST final Summary JSON to /summary")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    session_id = args.session_id.strip() or f"bench-{uuid.uuid4().hex[:8]}"
    writer = CsvWriter(args.csv or None)
    start = time.perf_counter()

    print(
        f"Starting WS benchmark: session={session_id} url={_ws_url(args.url)} "
        f"exercise={args.exercise} mode={args.mode}"
    )
    try:
        results = asyncio.run(_run_ws(args, session_id, writer))
    except KeyboardInterrupt:
        print("\nInterrupted by user.")
        results = []
    except Exception as exc:
        print(f"Benchmark error: {exc}", file=sys.stderr)
        writer.close()
        return 1
    finally:
        writer.close()

    duration_s = time.perf_counter() - start
    if not results:
        print("No frames processed.")
        return 0

    rtts = [float(r["rtt_ms"]) for r in results]
    infs = [float(r["inference_ms"]) for r in results]
    summary = _build_summary(args, session_id, results, duration_s)

    print("\n--- Benchmark Summary ---")
    print(f"Frames processed : {len(results)}")
    print(f"Duration         : {summary['duration_s']} s")
    print(f"Avg RTT          : {summary['avg_rtt_ms']} ms")
    print(f"P95 RTT          : {_percentile(rtts, 95):.2f} ms")
    print(f"Avg inference_ms : {sum(infs) / len(infs):.2f} ms")
    print(f"Total reps       : {summary['total_reps']}")
    print(f"Total errors     : {summary['total_errors']}")
    print(f"Mode counts      : {summary['mode_counts']}")
    if args.csv:
        print(f"CSV exported to  : {args.csv}")

    if args.send_summary:
        summary_url = _http_url(args.url) + "/summary"
        with httpx.Client(timeout=args.timeout) as client:
            resp = client.post(summary_url, json=summary)
            resp.raise_for_status()
            print(f"Summary synced   : {resp.json()}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
