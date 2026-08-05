import hashlib
import logging

import boto3
from botocore.config import Config
from langchain_core.documents import Document
from langchain_text_splitters import MarkdownHeaderTextSplitter, RecursiveCharacterTextSplitter

from app.config import get_settings
from app.services import vectorstore

logger = logging.getLogger(__name__)

_CHUNK_SIZE = 1200
_CHUNK_OVERLAP = 200


def _s3_client():
    """Plain boto3 S3 client in production; points at MinIO with path-style addressing when s3_endpoint_url is set."""
    settings = get_settings()
    if not settings.s3_endpoint_url:
        return boto3.client("s3")
    return boto3.client(
        "s3",
        endpoint_url=settings.s3_endpoint_url,
        aws_access_key_id=settings.s3_access_key_id,
        aws_secret_access_key=settings.s3_secret_access_key,
        config=Config(s3={"addressing_style": "path"}),
    )


def _safety_split(docs: list[Document]) -> list[Document]:
    """Markdown-header splitting can still leave oversized sections; re-split those."""
    splitter = RecursiveCharacterTextSplitter(
        chunk_size=_CHUNK_SIZE,
        chunk_overlap=_CHUNK_OVERLAP,
    )
    result: list[Document] = []
    for doc in docs:
        if len(doc.page_content) > _CHUNK_SIZE:
            result.extend(splitter.split_documents([doc]))
        else:
            result.append(doc)
    return result


def _chunk_markdown(text: str, source_name: str) -> list[Document]:
    splitter = MarkdownHeaderTextSplitter(
        headers_to_split_on=[("#", "h1"), ("##", "h2"), ("###", "h3")],
        strip_headers=False,
    )
    docs = splitter.split_text(text)
    for doc in docs:
        doc.metadata["source"] = source_name
    return _safety_split(docs)


async def collection_is_populated() -> bool:
    try:
        return await vectorstore.get_count() > 0
    except Exception:
        return False


def _fetch_s3_prefix(bucket: str, prefix: str) -> list[tuple[str, str]]:
    """Return (key, text) for every markdown/text object under prefix."""
    client = _s3_client()
    paginator = client.get_paginator("list_objects_v2")
    results = []
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            key = obj["Key"]
            if key == prefix or not (key.endswith(".md") or key.endswith(".txt")):
                continue
            body = client.get_object(Bucket=bucket, Key=key)["Body"].read().decode("utf-8")
            results.append((key, body))
    return results


async def run_ingestion() -> None:
    """Ingest every .md/.txt file under s3://<bucket>/knowledge/ into the vector store."""
    settings = get_settings()
    bucket = settings.s3_knowledge_bucket
    logger.info("Starting knowledge ingestion from s3://%s/knowledge/", bucket)

    files = _fetch_s3_prefix(bucket, "knowledge/")
    if not files:
        logger.error("No .md/.txt documents found in s3://%s/knowledge/", bucket)
        return

    for key, text in files:
        source_name = key.split("/")[-1].rsplit(".", 1)[0]
        document_id = hashlib.sha256(key.encode()).hexdigest()[:32]
        title = source_name.replace("-", " ").replace("_", " ").title()

        chunks = _chunk_markdown(text, source_name)
        chunk_texts = [c.page_content for c in chunks]

        await vectorstore.add_document(
            document_id=document_id,
            source=source_name,
            title=title,
            full_content=text,
            chunks=chunk_texts,
        )
        logger.info("Ingested %s: %d chunks", key, len(chunk_texts))
