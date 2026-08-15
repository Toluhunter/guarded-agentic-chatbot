# Testing

Three layers, each checking a different thing. Unit tests check code logic. Integration
tests check real database and storage calls. Evals check model judgment. See
[docs/evals.md](evals.md) for that third layer.

## Unit tests

`backend/tests/` mocks the LLM and uses `fakeredis` for Redis. Fast, no running
services required.

```bash
cd backend
uv run python -m pytest
```

## Integration tests

`backend/tests_integration/` runs the real database and storage code:
`vectorstore.py`'s Postgres+pgvector queries, `ingestion.py`'s S3/MinIO calls. No unit
test touches this code. Everything gets mocked there instead.

These tests need Postgres and MinIO reachable from your machine. Local dev keeps both
off host ports by default, matching Tier 1's private data tier, so bring them up with
the test override first:

```bash
docker compose -f docker-compose.yml -f docker-compose.test.yml up -d postgres minio
```

Then run the tests:

```bash
cd backend
uv run python -m pytest tests_integration/
```

### Isolation

These tests never touch your real data. `conftest.py` points the app at a separate
database (`guardedchatbot_test`) and a separate bucket (`knowledge-test`), both created
automatically on first run. Every test starts from a clean vector store: a fixture
calls `vectorstore.purge_current_provider()` before each one.

When you're done, bring Postgres and MinIO back to their normal, private state:

```bash
docker compose up -d postgres minio
```

This drops the test port mappings and restores local dev's default.
