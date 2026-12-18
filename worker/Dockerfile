# syntax=docker/dockerfile:1

# --- Stage 1 : builder — installe les dépendances dans un venv isolé ---
FROM python:3.12.16-slim-trixie AS builder
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# --- Stage 2 : image finale — seulement le venv et le code, pas pip ni son cache ---
FROM python:3.12.16-slim-trixie
WORKDIR /app
COPY --from=builder /opt/venv /opt/venv
COPY worker.py .
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1
USER 10001
EXPOSE 9100
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:9100/metrics', timeout=2)"]
CMD ["python", "worker.py"]