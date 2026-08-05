from functools import lru_cache
from urllib.parse import quote_plus

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime configuration: secrets are injected as env vars by ECS (see infra/ecs.tf), never fetched in-app."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    port: int = 8000
    aws_region: str = "ca-central-1"

    # 3000 = frontend run standalone (npm run dev); 3100 = frontend via docker-compose's host
    # port mapping. Both localhost and 127.0.0.1 variants are listed since a browser treats
    # them as different origins even though they're the same machine - whichever one is
    # actually typed into the address bar is what shows up as the Origin header.
    cors_origins: list[str] = [
        "http://localhost:3000",
        "http://127.0.0.1:3000",
        "http://localhost:3100",
        "http://127.0.0.1:3100",
    ]

    # API keys and Ollama's endpoint have no sensible universal default, so they stay blank,
    # populated from .env, see .env.example. Everything else below has a real default so the
    # app still works if .env is incomplete; override via .env or Terraform if you need to.
    llm_provider: str = "auto"

    # Keep these three in sync with infra/tier1/variables.tf's matching defaults.
    bedrock_model_id: str = "global.anthropic.claude-sonnet-4-6"
    bedrock_guard_model_id: str = "global.anthropic.claude-haiku-4-5-20251001-v1:0"
    bedrock_embedding_model_id: str = "amazon.titan-embed-text-v2:0"
    bedrock_embedding_dim: int = 1024  # Titan Embeddings v2

    openai_api_key: str = ""
    # Deliberately not named OPENAI_BASE_URL - the openai SDK reads that env var globally for
    # every client it constructs (embeddings included), not just the one this is wired into.
    openai_chat_base_url: str = ""
    openai_model_id: str = "gpt-5.6-sol"
    openai_guard_model_id: str = "gpt-5.6-luna"
    openai_embedding_base_url: str = ""
    openai_embedding_model_id: str = "text-embedding-3-small"
    openai_embedding_dim: int = 1536  # text-embedding-3-small, native
    # Truncates the request to openai_embedding_dim via the API's own "dimensions" param, instead
    # of just expecting it - needed for models whose native size exceeds pgvector's 2000-dim HNSW
    # index limit. Off by default since older models (e.g. ada-002) reject an unknown field.
    openai_embedding_send_dimensions: bool = False

    gemini_api_key: str = ""
    gemini_model_id: str = "gemini-3.5-flash"
    gemini_guard_model_id: str = "gemini-3.1-flash-lite"
    gemini_embedding_model_id: str = "gemini-embedding-001"
    gemini_embedding_dim: int = 768  # gemini-embedding-001, smallest of Google's recommended sizes

    # No universal default makes sense here, this is your own already-running server.
    ollama_base_url: str = ""
    ollama_chat_model: str = ""
    ollama_embedding_model: str = ""
    ollama_embedding_dim: int = 1024  # mxbai-embed-large, native

    # ElastiCache (Redis-compatible)
    redis_url: str = "redis://localhost:6379"
    session_ttl_seconds: int = 86400  # 1 day

    # RDS PostgreSQL + pgvector, assembled from parts
    db_host: str = "localhost"
    db_port: int = 5432
    db_name: str = "guardedchatbot"
    db_username: str = "postgres"
    db_password: str = "postgres"
    vector_collection: str = "knowledge_base"

    # Blank s3_endpoint_url = real S3 + task role; set it (MinIO) only in local dev.
    s3_knowledge_bucket: str = "change-me-knowledge-bucket"
    s3_endpoint_url: str = ""
    s3_access_key_id: str = ""
    s3_secret_access_key: str = ""

    # Blank = tracing disabled; set to a Phoenix collector URL to enable it.
    phoenix_collector_endpoint: str = ""

    # Auth for admin endpoints - one generated key, used identically by scripts/CI and the
    # frontend's admin panel. No default, deliberately - like the postgres image requiring
    # POSTGRES_PASSWORD, the app refuses to start without this actually set, rather than
    # shipping a guessable default credential.
    admin_api_key: str

    # History compaction
    compaction_token_threshold: int = 100000
    compaction_summary_reserve: int = 4000

    # Rate limiting
    rate_limit_messages: int = 30
    rate_limit_window_seconds: int = 60
    max_injection_attempts: int = 3

    @property
    def database_url(self) -> str:
        user = quote_plus(self.db_username)
        password = quote_plus(self.db_password)
        return f"postgresql://{user}:{password}@{self.db_host}:{self.db_port}/{self.db_name}"


@lru_cache
def get_settings() -> Settings:
    return Settings()
