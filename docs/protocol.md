# Contratto di Comunicazione — Smart Rep Counter (WebSocket)

Specifica v1 condivisa tra `mobile_app/` (Flutter) e `backend_service/` (FastAPI).  
Il contratto è **identico** sia quando il backend gira in locale come nodo **Edge** sia su **Google Cloud Run** (`MODE_LABEL=EDGE|CLOUD`), così il benchmark Edge vs Cloud è perfettamente simmetrico.

> **Privacy by design:** nessun frame, video grezzo o array di landmark viene persistito su Firebase. Solo il JSON `Summary` finale viene inviato a fine sessione.

---

## 1. Endpoint

| Protocollo | Path | Uso |
|---|---|---|
| `WS` | `/ws/analyze` | Streaming real-time dei frame e ricezione `PoseResult` |
| `GET` | `/health` | Healthcheck e lettura `mode_label` attivo (`EDGE` / `CLOUD`) |
| `POST` | `/summary` | Invio del solo riepilogo JSON a fine sessione (sync opzionale Firebase) |

URL tipici:
- **Edge (Docker locale in LAN):** `ws://<IP_PC>:8080/ws/analyze`
- **Cloud Run:** `wss://<SERVICE_URL>/ws/analyze`

---

## 2. Convenzioni immagini (allineate a `CameraService`)

Il `CameraController` di Flutter fornisce `CameraImage` grezzi (`YUV420` su Android, `BGRA8888` su iOS).  
Per il contratto v1 lato client → server:

- **Formato:** JPEG (consigliato quality `70–80`) o WebP, codificato in Base64 puro (senza prefisso `data:image/...`).
- **Risoluzione consigliata:** lato lungo max `640px` (buon compromesso tra accuratezza MediaPipe e banda).
- **Dimensione massima:** `MAX_IMAGE_BYTES` = 5 MB lato server (in pratica ~20–60 KB a frame).
- **Orientamento:** inviare `rotation_deg` (`0 | 90 | 180 | 270`, ricavato da `sensorOrientation`) e `is_mirrored` (`true` per fotocamera frontale). Il server ruota/specchia prima dell'inferenza, quindi i landmark tornano sempre nello spazio normalizzato `[0.0, 1.0]` dell'immagine dritta.
- **Backpressure (obbligatorio per real-time):** il client invia **al massimo 1 frame in volo alla volta** (oppure scarta i frame intermedi mantenendo solo il più recente) per evitare accumulo di latenza in coda.

---

## 3. Messaggi Client → Server (`WS /ws/analyze`)

Tutti i messaggi sono JSON testuali discriminati dal campo `"type"`.

### 3.1 `frame` — Invio di un frame video
```json
{
  "type": "frame",
  "session_id": "sess-20261221-001",
  "user_id": "demo@smartrepcounter.local",
  "exercise": "squats",
  "frame_id": 12,
  "timestamp_ms": 1734805200123,
  "mode": "AUTO",
  "format": "jpeg",
  "rotation_deg": 90,
  "is_mirrored": true,
  "image_b64": "/9j/4AAQSkZJRgABAQAAAQABAAD..."
}
```

| Campo | Tipo | Obbligatorio | Note |
|---|---|---|---|
| `type` | `"frame"` | no (default `"frame"`) | Tipo messaggio |
| `session_id` | `string` | sì | Isola stato FSM e smoothing |
| `user_id` | `string` | no (default `"anonymous"`) | Identificativo utente/demo |
| `exercise` | `string` | sì | Vedi sezione 6 |
| `frame_id` | `int >= 0` | sì | Progressivo sessione |
| `timestamp_ms` | `int >= 0` | sì | Timestamp invio client (echo in risposta per RTT) |
| `mode` | `"EDGE" \| "CLOUD" \| "AUTO"` | no (default `"AUTO"`) | Modalità richiesta dal client |
| `format` | `"jpeg" \| "webp"` | no (default `"jpeg"`) | Formato immagine |
| `rotation_deg` | `0 \| 90 \| 180 \| 270` | no (default `0`) | Rotazione necessaria per raddrizzare il frame |
| `is_mirrored` | `bool` | no (default `false`) | Specchiatura orizzontale (front camera) |
| `image_b64` | `string` | sì | Immagine JPEG/WebP in Base64 |

### 3.2 `ping` — Misura RTT di rete pura (senza inferenza)
```json
{
  "type": "ping",
  "timestamp_ms": 1734805200123
}
```

### 3.3 `reset` — Azzeramento stato sessione (tra due serie o cambio esercizio)
```json
{
  "type": "reset",
  "session_id": "sess-20261221-001"
}
```

---

## 4. Messaggi Server → Client (`WS /ws/analyze`)

### 4.1 `result` — Risultato analisi (mapping diretto su `PoseResult` in Flutter)
```json
{
  "type": "result",
  "session_id": "sess-20261221-001",
  "frame_id": 12,
  "mode_used": "EDGE",
  "client_ts_ms": 1734805200123,
  "inference_ms": 26.4,
  "payload_bytes": 38420,
  "pose_detected": true,
  "landmarks": [
    { "id": 11, "x": 0.42, "y": 0.25, "z": -0.11, "visibility": 0.99 },
    { "id": 23, "x": 0.44, "y": 0.56, "z": -0.05, "visibility": 0.98 }
  ],
  "highlight_segments": [
    { "start_idx": 11, "end_idx": 23, "severity": "error", "label": "excessive_forward_lean" }
  ],
  "reps": 3,
  "errors": 1,
  "state": "DESCENDING",
  "feedback": "Schiena dritta: non inclinarti troppo in avanti."
}
```

Calcolo latenza lato client:
- `rtt_ms = now_ms - client_ts_ms`
- `network_overhead_ms = max(0, rtt_ms - inference_ms)`

| Campo | Tipo | Descrizione |
|---|---|---|
| `type` | `"result"` | Tipo messaggio |
| `session_id` | `string` | Echo della sessione |
| `frame_id` | `int` | Echo del frame |
| `mode_used` | `"EDGE" \| "CLOUD"` | Nodo che ha eseguito l'inferenza (`MODE_LABEL`) |
| `client_ts_ms` | `int` | Echo di `timestamp_ms` del client |
| `inference_ms` | `float` | Tempo server (decode + MediaPipe + FSM) in ms |
| `payload_bytes` | `int` | Dimensione in byte del messaggio ricevuto |
| `pose_detected` | `bool` | `true` se MediaPipe ha rilevato una persona |
| `landmarks` | `array` | Indici MediaPipe `0–32`, coordinate `x,y ∈ [0,1]`, `visibility ∈ [0,1]` |
| `highlight_segments` | `array` | Segmenti da colorare (`severity`: `"info" \| "warning" \| "error"`) |
| `reps` | `int` | Conteggio cumulativo ripetizioni nella sessione |
| `errors` | `int` | Conteggio cumulativo errori tecnici nella sessione |
| `state` | `string` | Stato corrente FSM (es. `IDLE`, `STANDING`, `DESCENDING`, `BOTTOM`, `ASCENDING`) |
| `feedback` | `string` | Messaggio sintetico in italiano mostrabile a schermo |

### 4.2 `pong`
```json
{
  "type": "pong",
  "mode_used": "EDGE",
  "client_ts_ms": 1734805200123,
  "server_ts_ms": 1734805200140
}
```

### 4.3 `reset_ok`
```json
{
  "type": "reset_ok",
  "session_id": "sess-20261221-001"
}
```

### 4.4 `error` (non chiude il WebSocket)
```json
{
  "type": "error",
  "code": "invalid_image",
  "message": "Impossibile decodificare il frame JPEG/WebP.",
  "session_id": "sess-20261221-001",
  "frame_id": 12,
  "mode_used": "EDGE"
}
```

Codici errore standard:
- `validation_error` — JSON non conforme allo schema
- `unsupported_exercise` — esercizio non riconosciuto o non ancora supportato
- `invalid_image` — Base64 invalido o formato diverso da JPEG/WebP
- `payload_too_large` — frame oltre `MAX_IMAGE_BYTES`
- `timeout` — inferenza oltre `ANALYSIS_TIMEOUT_S`
- `backend_unavailable` — MediaPipe non inizializzato

---

## 5. Endpoint HTTP di supporto

### 5.1 `GET /health`
```json
{
  "status": "ok",
  "mode_label": "EDGE",
  "pose_ready": true,
  "firebase_enabled": false,
  "active_sessions": 0,
  "version": "1.0.0"
}
```

### 5.2 `POST /summary`
Accetta **solo** dati aggregati (`extra="forbid"`, campi extra come immagini o landmark vengono rifiutati con `422`).

Richiesta:
```json
{
  "session_id": "sess-20261221-001",
  "user_id": "demo@smartrepcounter.local",
  "exercise": "squats",
  "total_reps": 10,
  "total_errors": 2,
  "duration_s": 42.6,
  "avg_rtt_ms": 58.3,
  "mode_counts": {
    "EDGE": 280,
    "CLOUD": 40
  }
}
```

Risposta `200 OK`:
```json
{
  "status": "ok",
  "session_id": "sess-20261221-001",
  "mode_used": "EDGE",
  "firebase_synced": false,
  "document_path": null,
  "detail": "Firebase disabled or credentials not configured."
}
```

---

## 6. ID esercizi (stato attuale backend)

Implementati nella FSM del backend (`backend_service/app/fsm_exercises.py`):
- `squats` (alias: `squat`) — già presente in `mobile_app`
- `push_ups` (alias: `push_up`, `pushups`, `pushup`) — già presente in `mobile_app`
- `curl` (alias: `curls`, `bicep_curl`, `bicep_curls`)

Non ancora implementato (restituisce `error` con codice `unsupported_exercise`):
- `pull_ups` *(presente in `mobile_app`, da aggiungere in fase successiva)*

---

## 7. Punti aperti da confermare con il compagno

1. **Coppia esercizi v1:** confermare se tenere `squats` + `curl` (aggiungendo `curl` in `workout_viewmodel.dart`) oppure partire da `squats` + `push_ups`.
2. **Pre-processing frame su Flutter:** confermare che `mobile_app` convertirà `CameraImage` in JPEG (~640px) passando `rotation_deg` e `is_mirrored` prima di inviare su `WS /ws/analyze`.
3. **Inizio benchmark:** decidere se usare da subito JSON + Base64 (più semplice da debuggare) oppure prevedere in fase 2 il trasporto binario JPEG per confrontare banda e latenza.
