import os

os.environ["DB_HOST"] = "localhost"
os.environ["DB_NAME"] = "guardedchatbot_test"
os.environ["S3_ENDPOINT_URL"] = "http://localhost:9000"
os.environ["S3_KNOWLEDGE_BUCKET"] = "knowledge-test"
os.environ.setdefault("ADMIN_API_KEY", "test-admin-key")

import asyncpg
import boto3
import pytest
from botocore.config import Config
from botocore.exceptions import ClientError

from app.config import get_settings
from app.services import vectorstore

settings = get_settings()


async def _ensure_test_database() -> None:
    admin_dsn = (
        f"postgresql://{settings.db_username}:{settings.db_password}"
        f"@{settings.db_host}:{settings.db_port}/postgres"
    )
    conn = await asyncpg.connect(admin_dsn)
    try:
        exists = await conn.fetchval(
            "SELECT 1 FROM pg_database WHERE datname = $1", settings.db_name
        )
        if not exists:
            await conn.execute(f'CREATE DATABASE "{settings.db_name}"')
    finally:
        await conn.close()


def _ensure_test_bucket() -> None:
    client = boto3.client(
        "s3",
        endpoint_url=settings.s3_endpoint_url,
        aws_access_key_id=settings.s3_access_key_id,
        aws_secret_access_key=settings.s3_secret_access_key,
        config=Config(s3={"addressing_style": "path"}),
    )
    try:
        client.create_bucket(Bucket=settings.s3_knowledge_bucket)
    except ClientError as e:
        if e.response["Error"]["Code"] not in ("BucketAlreadyOwnedByYou", "BucketAlreadyExists"):
            raise


@pytest.fixture(scope="session", autouse=True)
async def _test_infra():
    await _ensure_test_database()
    _ensure_test_bucket()
    yield
    await vectorstore.close()


@pytest.fixture(autouse=True)
async def _clean_vectorstore():
    await vectorstore.purge_current_provider()
    yield
