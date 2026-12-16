# syntax=docker/dockerfile:1
FROM python:3.13-slim

ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION} \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .

# Run as a non-root user (matches runAsNonRoot in the Deployment)
RUN useradd --uid 10001 --no-create-home appuser
USER 10001

EXPOSE 8080
# One worker so /metrics counters are not split across processes
CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "1", "--threads", "4", "--access-logfile", "-", "app:app"]
