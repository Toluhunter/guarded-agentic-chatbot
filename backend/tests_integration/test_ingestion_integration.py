import hashlib

from app.config import get_settings
from app.services import ingestion, vectorstore

settings = get_settings()


def _upload_fixture(key: str, text: str) -> None:
    client = ingestion._s3_client()
    client.put_object(Bucket=settings.s3_knowledge_bucket, Key=key, Body=text.encode())


async def test_run_ingestion_makes_content_searchable():
    _upload_fixture(
        "knowledge/narwhals.md",
        "# Narwhals\n\nNarwhals are Arctic whales known for their long spiral tusk.",
    )

    await ingestion.run_ingestion()

    results = await vectorstore.search_documents("Arctic whale with a tusk", k=3)
    assert any(r["title"] == "Narwhals" for r in results)


async def test_run_ingestion_skips_non_markdown_files():
    _upload_fixture("knowledge/narwhals.md", "# Narwhals\n\nArctic whale with a tusk.")
    _upload_fixture("knowledge/notes.bin", "not text content that should be ingested")

    await ingestion.run_ingestion()

    bin_document_id = hashlib.sha256(b"knowledge/notes.bin").hexdigest()[:32]
    assert await vectorstore.get_document(bin_document_id) is None
