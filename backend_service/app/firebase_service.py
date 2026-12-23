"""Firebase Admin service for JWT authentication and Firestore session summaries.

Compatible with both local Edge nodes (GOOGLE_APPLICATION_CREDENTIALS file)
and Google Cloud Run (Application Default Credentials). Degrades gracefully
without crashing when credentials are absent in local dev environments.
"""

from __future__ import annotations

import logging
import os
from typing import Any, Optional

logger = logging.getLogger("smart_repcounter.firebase")

try:
    import firebase_admin  # type: ignore[import-not-found]
    from firebase_admin import auth, credentials, firestore  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - optional in lightweight test environments
    firebase_admin = None  # type: ignore[assignment]
    auth = None  # type: ignore[assignment]
    credentials = None  # type: ignore[assignment]
    firestore = None  # type: ignore[assignment]

_initialized: bool = False
_firebase_ready: bool = False
_firestore_client: Any = None
_init_detail: str = "Firebase non inizializzato."


def _ensure_initialized() -> bool:
    """Lazy, idempotent Firebase Admin initialization (Edge local & Cloud Run)."""
    global _initialized, _firebase_ready, _firestore_client, _init_detail

    if _initialized:
        return _firebase_ready
    _initialized = True

    if firebase_admin is None:
        _init_detail = "Pacchetto firebase-admin non installato."
        logger.warning(_init_detail)
        return False

    try:
        if not firebase_admin._apps:
            creds_path = os.getenv("GOOGLE_APPLICATION_CREDENTIALS", "").strip()
            if creds_path:
                if os.path.isfile(creds_path):
                    cred = credentials.Certificate(creds_path)
                    firebase_admin.initialize_app(cred)
                    logger.info("Firebase Admin inizializzato da GOOGLE_APPLICATION_CREDENTIALS.")
                else:
                    _init_detail = f"File GOOGLE_APPLICATION_CREDENTIALS non trovato: {creds_path}"
                    logger.warning(_init_detail)
                    return False
            else:
                # Su Google Cloud Run usa automaticamente Application Default Credentials (ADC).
                firebase_admin.initialize_app()
                logger.info("Firebase Admin inizializzato con Application Default Credentials (ADC).")

        _firestore_client = firestore.client()
        _firebase_ready = True
        _init_detail = "Firebase Admin pronto."
    except Exception as exc:  # pragma: no cover - external SDK / missing local ADC
        _firebase_ready = False
        _firestore_client = None
        _init_detail = f"Firebase Admin non disponibile (modalita degradata): {exc}"
        logger.warning(_init_detail)

    return _firebase_ready


def is_firebase_ready() -> bool:
    """Return True if Firebase Admin SDK and Firestore client are initialized."""
    return _ensure_initialized()


def get_init_detail() -> str:
    """Return diagnostic string for the current Firebase Admin state."""
    _ensure_initialized()
    return _init_detail


def verify_user_token(id_token: str) -> Optional[str]:
    """Verify a Firebase ID Token (JWT) and return the authenticated user's UID.

    Returns ``None`` if the token is empty, invalid, expired, or Firebase Admin
    is not initialized.
    """
    token = (id_token or "").strip()
    if not token:
        return None
    if not _ensure_initialized() or auth is None:
        logger.warning("Verifica JWT saltata: %s", _init_detail)
        return None

    try:
        decoded = auth.verify_id_token(token)
        uid = decoded.get("uid")
        return str(uid) if uid else None
    except Exception as exc:
        logger.warning("Firebase ID token non valido o scaduto: %s", exc)
        return None


def save_workout_summary(uid: str, summary: dict[str, Any]) -> str:
    """Persist aggregated workout summary under ``users/{uid}/sessions/{sessionId}``.

    Adds ``firestore.SERVER_TIMESTAMP`` in the ``timestamp`` field and returns
    the generated Firestore document ID.
    """
    clean_uid = (uid or "").strip()
    if not clean_uid:
        raise ValueError("UID utente obbligatorio per salvare la sessione.")

    if not _ensure_initialized() or _firestore_client is None or firestore is None:
        raise RuntimeError(_init_detail)

    payload = dict(summary)
    payload["timestamp"] = firestore.SERVER_TIMESTAMP

    doc_ref = (
        _firestore_client.collection("users")
        .document(clean_uid)
        .collection("sessions")
        .document()
    )
    doc_ref.set(payload)
    logger.info("Sessione salvata su Firestore: users/%s/sessions/%s", clean_uid, doc_ref.id)
    return str(doc_ref.id)
