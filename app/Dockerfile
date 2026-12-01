# Keep the runtime image small. The CI workflow builds this same Dockerfile.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=dev

WORKDIR /app

# Install dependencies before application source so Docker can reuse this layer.
COPY requirements.txt ./
RUN pip install --no-cache-dir --disable-pip-version-check -r requirements.txt \
    && useradd --create-home --uid 10001 appuser

COPY src ./src
RUN chown -R appuser:appuser /app

# The application does not need root privileges at runtime.
USER appuser
EXPOSE 8000

# Keep the image health signal aligned with the Kubernetes probes.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)"

CMD ["uvicorn", "src.main:app", "--host", "0.0.0.0", "--port", "8000"]
