"""Optional Firebase sync service that persists ONLY workout Summary JSON."""

from __future__ import annotations

import json
import logging
import os
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Optional

from .schemas import Summary

logger = logging.getLogger(__name__)

try:
    import firebase_admin  # type: ignore[import-not-found]
    from firebase_admin import credentials, db, firestore  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - optional in lightweight test environments
    firebase_admin = None  # type: ignore[assignment]
    credentials = None  # type: ignore[assignment]
    db = None  # type: ignore[assignment]
    firestore = None  # type: ignore[assignment]


@dataclass
class SyncResult:
    """Result returned after attempting to store a Summary in Firebase."""

    synced: bool
    backend: Optional[str] = None
    document_path: Optional[str] = None
    detail: Optional[str] = None


class FirebaseSync:
    """Persists ONLY summary JSON documents to Firestore or Realtime Database.

    Never stores raw frames, videos, or pose landmarks. Disabled cleanly in local
    environments when credentials are not configured.
    """

    def __init__(self) -> None:
        self.enabled: bool = False
        self.backend: Optional[str] = None
        self.collection: str = os.getenv("FIREBASE_COLLECTION", "workout_summaries").strip() or "workout_summaries"
        self.database_url: Optional[str] = os.getenv("FIREBASE_DATABASE_URL") or None
        self._firestore_client = None
        self._init_detail: str = "Firebase not initialized."
        self._initialize()

    def _initialize(self) -> None:
        flag = os.getenv("FIREBASE_ENABLED", "auto").strip().lower()
        if flag in ("0", "false", "no", "off"):
            self._init_detail = "Firebase disabled via FIREBASE_ENABLED."
            logger.info(self._init_detail)
            return

        if firebase_admin is None:
            self._init_detail = "firebase-admin package is not installed."
            logger.info(self._init_detail)
            return

        backend_pref = os.getenv("FIREBASE_BACKEND", "firestore").strip().lower()
        if backend_pref not in ("firestore", "rtdb"):
            self._init_detail = f"Invalid FIREBASE_BACKEND='{backend_pref}'. Expected 'firestore' or 'rtdb'."
            logger.warning(self._init_detail)
            return

        cred = self._load_credentials(strict=(flag in ("1", "true", "yes", "on")))
        if cred is None:
            return

        options: dict[str, str] = {}
        project_id = os.getenv("FIREBASE_PROJECT_ID") or os.getenv("GOOGLE_CLOUD_PROJECT")
        if project_id:
            options["projectId"] = project_id
        if self.database_url:
            options["databaseURL"] = self.database_url

        if backend_pref == "rtdb" and not self.database_url:
            self._init_detail = "FIREBASE_DATABASE_URL is required when FIREBASE_BACKEND=rtdb."
            logger.warning(self._init_detail)
            return

        try:
            if not firebase_admin._apps:
                firebase_admin.initialize_app(cred, options or None)
            if backend_pref == "firestore":
                self._firestore_client = firestore.client()
            self.backend = backend_pref
            self.enabled = True
            self._init_detail = f"Firebase ready ({backend_pref})."
            logger.info("FirebaseSync initialized (backend='%s', target='%s').", backend_pref, self.collection)
        except Exception as exc:  # pragma: no cover - external SDK error path
            self.enabled = False
            self.backend = None
            self._init_detail = f"Firebase initialization failed: {exc}"
            logger.warning(self._init_detail)

    def _load_credentials(self, strict: bool):
        creds_json = os.getenv("FIREBASE_CREDENTIALS_JSON")
        creds_path = os.getenv("GOOGLE_APPLICATION_CREDENTIALS")

        if creds_json:
            try:
                return credentials.Certificate(json.loads(creds_json))
            except Exception as exc:
                self._init_detail = f"Invalid FIREBASE_CREDENTIALS_JSON: {exc}"
                logger.warning(self._init_detail)
                return None

        if creds_path:
            if os.path.isfile(creds_path):
                return credentials.Certificate(creds_path)
            self._init_detail = f"GOOGLE_APPLICATION_CREDENTIALS file not found: {creds_path}"
            logger.warning(self._init_detail)
            return None

        # On Cloud Run (K_SERVICE set), use Application Default Credentials.
        if strict or os.getenv("K_SERVICE"):
            try:
                return credentials.ApplicationDefault()
            except Exception as exc:
                self._init_detail = f"Firebase ADC unavailable: {exc}"
                logger.warning(self._init_detail)
                return None

        self._init_detail = (
            "Firebase credentials not configured; running in local dry-run mode. "
            "Set GOOGLE_APPLICATION_CREDENTIALS or FIREBASE_CREDENTIALS_JSON to enable sync."
        )
        logger.info(self._init_detail)
        return None

    def save_summary(self, summary: Summary) -> SyncResult:
        """Persist only the validated Summary JSON payload (no images or landmarks)."""
        if not self.enabled or not self.backend:
            return SyncResult(synced=False, backend=None, document_path=None, detail=self._init_detail)

        payload = summary.model_dump(mode="json")
        payload["synced_at"] = datetime.now(timezone.utc).isoformat()

        try:
            if self.backend == "firestore":
                doc_ref = self._firestore_client.collection(self.collection).document(summary.session_id)
                doc_ref.set(payload)
                return SyncResult(
                    synced=True,
                    backend="firestore",
                    document_path=f"{self.collection}/{summary.session_id}",
                )

            if self.backend == "rtdb":
                ref_path = f"{self.collection}/{summary.session_id}"
                db.reference(ref_path).set(payload)
                return SyncResult(synced=True, backend="rtdb", document_path=ref_path)

            return SyncResult(synced=False, backend=None, detail="Unknown Firebase backend.")
        except Exception as exc:  # pragma: no cover - external SDK/network error path
            logger.error("Failed to sync summary for session '%s': %s", summary.session_id, exc)
            return SyncResult(synced=False, backend=self.backend, detail=f"Firebase write failed: {exc}")
