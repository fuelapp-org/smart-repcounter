# syntax=docker/dockerfile:1
# Unified reproducible container for Smart Rep Counter (Edge Docker & Google Cloud Run).
# Note: On Apple Silicon Macs, build with `--platform linux/amd64` to match mediapipe
# prebuilt manylinux wheels and the Cloud Run execution architecture.
FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PORT=8080 \
    MODE_LABEL=EDGE \
    ANALYSIS_TIMEOUT_S=5.0 \
    FIREBASE_ENABLED=auto

RUN apt-get update && apt-get install -y --no-install-recommends \
    libglib2.0-0 \
    libgl1 \
    libsm6 \
    libxext6 \
    libxrender1 \
    libgomp1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt .
RUN pip install --upgrade pip && pip install --no-cache-dir -r requirements.txt

COPY app ./app

RUN useradd --create-home --shell /bin/bash appuser \
    && chown -R appuser:appuser /app /usr/local/lib/python3.11/site-packages/mediapipe
USER appuser

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import os, urllib.request; port = os.getenv('PORT', '8080'); urllib.request.urlopen(f'http://127.0.0.1:{port}/health', timeout=3)" || exit 1

# Single worker keeps per-session FSM state consistent in memory within each container.
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8080} --workers 1"]

