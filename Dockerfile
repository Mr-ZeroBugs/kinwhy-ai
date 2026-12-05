# KinWhy AI Cloud Inference Server (Railway / HF Spaces / Cloud Run)
# Runs SegFormer-B2 v7_fp16 + Parallel Decision Layer + Hardened SSE (--workers 1).
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    FOOD_MODEL_ONNX=/app/model/segformer_v7_fp16.onnx \
    FOOD_MODEL_META=/app/model/model.json \
    PRELOAD_MODEL=1 \
    SERVE_STATIC=0 \
    PORT=8080

WORKDIR /app
COPY requirements.txt requirements-server.txt ./
RUN pip install --no-cache-dir -r requirements-server.txt

COPY backend/ backend/
COPY public/models/segformer_v7_fp16.onnx public/models/model.json model/

RUN useradd --system --uid 10001 app && chown -R app /app
USER app

# Single worker locked for in-memory SSE broadcast queue + keep-alive for reverse proxies.
CMD exec uvicorn backend.app:app --host 0.0.0.0 --port ${PORT} --workers 1 --timeout-keep-alive 75 --proxy-headers --forwarded-allow-ips="*"
