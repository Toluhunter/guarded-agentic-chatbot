import os

os.environ.setdefault("ADMIN_API_KEY", "test-admin-key")
os.environ.setdefault("S3_KNOWLEDGE_BUCKET", "test-bucket")

import fakeredis
import pytest
from fastapi.testclient import TestClient

import app.services.history as history_module
from app.config import get_settings

get_settings.cache_clear()

from app.main import app  # noqa: E402


@pytest.fixture
def client() -> TestClient:
    return TestClient(app)


@pytest.fixture
async def fake_redis():
    client = fakeredis.FakeAsyncRedis(decode_responses=True)
    history_module._client = client
    yield client
    await client.aclose()
    history_module._client = None
