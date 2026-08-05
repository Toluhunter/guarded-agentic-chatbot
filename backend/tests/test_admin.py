from app.config import get_settings

settings = get_settings()


def test_ingest_rejects_missing_token(client):
    resp = client.post("/admin/ingest")
    assert resp.status_code in (401, 403)  # HTTPBearer returns 403 with no Authorization header at all


def test_ingest_rejects_wrong_key(client):
    resp = client.post("/admin/ingest", headers={"Authorization": "Bearer wrong-key"})
    assert resp.status_code == 401


def test_ingest_accepts_correct_key(client, monkeypatch):
    monkeypatch.setattr("app.routers.admin.run_ingestion", _fake_run_ingestion)
    monkeypatch.setattr("app.routers.admin.vectorstore.get_count", _fake_get_count)
    resp = client.post(
        "/admin/ingest", headers={"Authorization": f"Bearer {settings.admin_api_key}"}
    )
    assert resp.status_code == 200
    assert resp.json() == {"status": "ok", "chunk_count": 3}


async def _fake_run_ingestion() -> None:
    return None


async def _fake_get_count() -> int:
    return 3
