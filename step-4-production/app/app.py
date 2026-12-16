"""Tiny demo service for the Argo CD production-readiness lab.

Endpoints:
  /         JSON with the running version and pod name
  /healthz  liveness probe
  /readyz   readiness probe
  /metrics  Prometheus metrics

Environment:
  APP_VERSION  set by the image build (defaults to "dev")
  FAIL_RATE    0.0-1.0, share of "/" requests that return HTTP 500.
               Used in the runbook drills to trigger alerts and rollbacks.
"""
import os
import random
import socket
import time

from flask import Flask, Response, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

app = Flask(__name__)

APP_VERSION = os.environ.get("APP_VERSION", "dev")

REQUESTS = Counter(
    "demo_http_requests_total", "HTTP requests", ["method", "path", "status"]
)
LATENCY = Histogram("demo_http_request_duration_seconds", "Request latency", ["path"])


def fail_rate() -> float:
    try:
        return min(max(float(os.environ.get("FAIL_RATE", "0")), 0.0), 1.0)
    except ValueError:
        return 0.0


@app.before_request
def _start_timer():
    request._start = time.perf_counter()


@app.after_request
def _record(response):
    if request.path != "/metrics":
        LATENCY.labels(request.path).observe(time.perf_counter() - request._start)
        REQUESTS.labels(request.method, request.path, str(response.status_code)).inc()
    return response


@app.get("/")
def index():
    if random.random() < fail_rate():
        return jsonify(error="simulated failure", version=APP_VERSION), 500
    return jsonify(app="argocd-demo-app", version=APP_VERSION, pod=socket.gethostname())


@app.get("/healthz")
def healthz():
    return "ok"


@app.get("/readyz")
def readyz():
    return "ready"


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)
