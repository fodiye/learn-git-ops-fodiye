import app as demo


def client():
    demo.app.testing = True
    return demo.app.test_client()


def test_index_returns_version(monkeypatch):
    monkeypatch.setenv("FAIL_RATE", "0")
    r = client().get("/")
    assert r.status_code == 200
    assert r.get_json()["app"] == "argocd-demo-app"


def test_probes():
    c = client()
    assert c.get("/healthz").status_code == 200
    assert c.get("/readyz").status_code == 200


def test_fail_rate_one_always_fails(monkeypatch):
    monkeypatch.setenv("FAIL_RATE", "1")
    assert client().get("/").status_code == 500


def test_metrics_exposed():
    c = client()
    c.get("/healthz")
    body = c.get("/metrics").get_data(as_text=True)
    assert "demo_http_requests_total" in body
