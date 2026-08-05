import hashlib
import logging
from typing import TYPE_CHECKING

import asyncpg
from langchain_aws import BedrockEmbeddings
from langchain_google_genai import GoogleGenerativeAIEmbeddings
from langchain_openai import OpenAIEmbeddings

from app.config import get_settings
from app.services.providers import resolve_provider

if TYPE_CHECKING:
    from langchain_ollama import OllamaEmbeddings

    EmbeddingsClient = (
        BedrockEmbeddings | OpenAIEmbeddings | GoogleGenerativeAIEmbeddings | OllamaEmbeddings
    )

logger = logging.getLogger(__name__)
settings = get_settings()

_pool: asyncpg.Pool | None = None
_embeddings: "EmbeddingsClient | None" = None

# Fixed allowlist for SQL identifiers, only these four strings can ever reach an f-string into
# SQL, so this stays hardcoded even though the dimensions below are env-configurable.
_KNOWN_PROVIDERS = ("bedrock", "openai", "gemini", "ollama")


def _embedding_dim(provider: str) -> int:
    return {
        "bedrock": settings.bedrock_embedding_dim,
        "openai": settings.openai_embedding_dim,
        "gemini": settings.gemini_embedding_dim,
        "ollama": settings.ollama_embedding_dim,
    }[provider]


class EmbeddingDimensionMismatch(Exception):
    """The active provider's embedding size doesn't match its existing table."""


def _table_names(provider: str) -> tuple[str, str, str]:
    if provider not in _KNOWN_PROVIDERS:
        raise ValueError(f"Unknown provider: {provider}")
    return f"documents_{provider}", f"chunks_{provider}", f"chunks_{provider}_embedding_idx"


def _schema_sql(provider: str) -> str:
    documents_table, chunks_table, index_name = _table_names(provider)
    dim = _embedding_dim(provider)
    # CREATE TABLE covers fresh tables; the ALTER statements retrofit created_at/updated_at onto
    # tables that already existed before these columns were added, both are idempotent.
    return f"""
    CREATE EXTENSION IF NOT EXISTS vector;

    CREATE TABLE IF NOT EXISTS {documents_table} (
        id TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
    ALTER TABLE {documents_table}
        ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();
    ALTER TABLE {documents_table}
        ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

    CREATE TABLE IF NOT EXISTS {chunks_table} (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL REFERENCES {documents_table}(id) ON DELETE CASCADE,
        content TEXT NOT NULL,
        embedding vector({dim}) NOT NULL,
        created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
    ALTER TABLE {chunks_table}
        ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();
    ALTER TABLE {chunks_table}
        ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

    CREATE INDEX IF NOT EXISTS {index_name}
        ON {chunks_table} USING hnsw (embedding vector_cosine_ops);
    """


def _get_embeddings() -> "EmbeddingsClient":
    global _embeddings
    if _embeddings is None:
        provider = resolve_provider()
        if provider == "openai":
            _embeddings = OpenAIEmbeddings(
                model=settings.openai_embedding_model_id,
                api_key=settings.openai_api_key,
                base_url=settings.openai_embedding_base_url or None,
                dimensions=(
                    settings.openai_embedding_dim
                    if settings.openai_embedding_send_dimensions
                    else None
                ),
            )
        elif provider == "gemini":
            _embeddings = GoogleGenerativeAIEmbeddings(
                model=settings.gemini_embedding_model_id,
                google_api_key=settings.gemini_api_key,
                # gemini-embedding-001's native output is 3072-dim (Matryoshka-truncatable);
                # without this it ignores gemini_embedding_dim and the table's vector(768)
                # column rejects the response as a dimension mismatch.
                output_dimensionality=settings.gemini_embedding_dim,
            )
        elif provider == "ollama":
            from langchain_ollama import OllamaEmbeddings

            _embeddings = OllamaEmbeddings(
                model=settings.ollama_embedding_model, base_url=settings.ollama_base_url
            )
        else:
            _embeddings = BedrockEmbeddings(
                model_id=settings.bedrock_embedding_model_id, region_name=settings.aws_region
            )
    return _embeddings


async def get_pool() -> asyncpg.Pool:
    global _pool
    if _pool is None:
        _pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=10)
        async with _pool.acquire() as conn:
            await conn.execute(_schema_sql(resolve_provider()))
    return _pool


async def get_count() -> int:
    _, chunks_table, _ = _table_names(resolve_provider())
    pool = await get_pool()
    async with pool.acquire() as conn:
        return await conn.fetchval(f"SELECT count(*) FROM {chunks_table}")


async def add_document(document_id: str, source: str, title: str, full_content: str, chunks: list[str]) -> None:
    """Store a document plus its pre-split chunks, embedding each chunk."""
    if not chunks:
        return

    embedder = _get_embeddings()
    vectors = await embedder.aembed_documents(chunks)

    documents_table, chunks_table, _ = _table_names(resolve_provider())
    pool = await get_pool()
    try:
        async with pool.acquire() as conn:
            async with conn.transaction():
                await conn.execute(
                    f"""
                    INSERT INTO {documents_table} (id, source, title, content)
                    VALUES ($1, $2, $3, $4)
                    ON CONFLICT (id) DO UPDATE
                        SET source = EXCLUDED.source, title = EXCLUDED.title,
                            content = EXCLUDED.content, updated_at = now()
                    """,
                    document_id, source, title, full_content,
                )
                # Delete the previous chunk set first so a re-ingestion with different chunk
                # boundaries never leaves orphaned stale chunks behind under old hash IDs.
                await conn.execute(
                    f"DELETE FROM {chunks_table} WHERE document_id = $1", document_id
                )
                for chunk_text, vector in zip(chunks, vectors, strict=True):
                    chunk_id = hashlib.sha256(
                        f"{document_id}:{chunk_text}".encode()
                    ).hexdigest()[:32]
                    await conn.execute(
                        f"""
                        INSERT INTO {chunks_table} (id, document_id, content, embedding)
                        VALUES ($1, $2, $3, $4)
                        ON CONFLICT (id) DO UPDATE
                            SET content = EXCLUDED.content, embedding = EXCLUDED.embedding,
                                updated_at = now()
                        """,
                        chunk_id, document_id, chunk_text, str(vector),
                    )
    except asyncpg.exceptions.PostgresError as e:
        if "dimensions" not in str(e):
            raise
        logger.error(
            "Embedding dimension mismatch on %s: the model behind this provider changed since "
            "%s was last ingested. Fix: POST /admin/ingest?force=true to drop %s/%s and re-ingest.",
            resolve_provider(), chunks_table, documents_table, chunks_table,
        )
        raise EmbeddingDimensionMismatch from e


async def search_documents(query: str, k: int = 5) -> list[dict]:
    """Document-level search used by the agent's search_knowledge_base tool."""
    provider = resolve_provider()
    documents_table, chunks_table, _ = _table_names(provider)
    query_vector = await _get_embeddings().aembed_query(query)
    pool = await get_pool()
    try:
        async with pool.acquire() as conn:
            rows = await conn.fetch(
                f"""
                SELECT document_id, title, snippet FROM (
                    SELECT DISTINCT ON (d.id) d.id AS document_id, d.title, c.content AS snippet,
                           c.embedding <=> $1 AS distance
                    FROM {chunks_table} c
                    JOIN {documents_table} d ON d.id = c.document_id
                    ORDER BY d.id, c.embedding <=> $1
                ) ranked
                ORDER BY distance
                LIMIT $2
                """,
                str(query_vector), k,
            )
            return [dict(r) for r in rows]
    except asyncpg.exceptions.PostgresError as e:
        if "dimensions" not in str(e):
            raise
        logger.error(
            "Embedding dimension mismatch on %s: the query embedding doesn't match what's stored "
            "in %s. Fix: POST /admin/ingest?force=true to drop %s/%s and re-ingest.",
            provider, chunks_table, documents_table, chunks_table,
        )
        raise EmbeddingDimensionMismatch from e


async def get_document(document_id: str) -> dict | None:
    documents_table, _, _ = _table_names(resolve_provider())
    pool = await get_pool()
    async with pool.acquire() as conn:
        row = await conn.fetchrow(
            f"SELECT id AS document_id, title, content FROM {documents_table} WHERE id = $1",
            document_id,
        )
        return dict(row) if row else None


async def delete_by_source(sources: list[str]) -> None:
    documents_table, _, _ = _table_names(resolve_provider())
    pool = await get_pool()
    async with pool.acquire() as conn:
        await conn.execute(
            f"DELETE FROM {documents_table} WHERE source = ANY($1::text[])", sources
        )


async def purge_current_provider() -> None:
    """Drops and recreates the active provider's tables, for the /admin/ingest force-reset path."""
    documents_table, chunks_table, _ = _table_names(resolve_provider())
    pool = await get_pool()
    async with pool.acquire() as conn:
        await conn.execute(f"DROP TABLE IF EXISTS {chunks_table}, {documents_table} CASCADE")
        await conn.execute(_schema_sql(resolve_provider()))


async def close() -> None:
    global _pool
    if _pool:
        await _pool.close()
        _pool = None
