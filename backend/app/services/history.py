import json
import uuid

import redis.asyncio as aioredis
from langchain_core.messages import BaseMessage, messages_from_dict, messages_to_dict

from app.config import get_settings

settings = get_settings()

_client: aioredis.Redis | None = None


def get_client() -> aioredis.Redis:
    """redis_url points at the ElastiCache primary endpoint in deployments
    (use rediss:// if in-transit encryption is enabled on the cluster)."""
    global _client
    if _client is None:
        _client = aioredis.from_url(settings.redis_url, decode_responses=True)
    return _client


def new_session_id() -> str:
    return str(uuid.uuid4())


def _messages_key(session_id: str) -> str:
    return f"session:{session_id}:messages"


def _summary_key(session_id: str) -> str:
    return f"session:{session_id}:summary"


async def session_exists(session_id: str) -> bool:
    client = get_client()
    return bool(await client.exists(_messages_key(session_id)))


async def load_history(session_id: str) -> tuple[list[BaseMessage], str]:
    client = get_client()
    raw_messages = await client.get(_messages_key(session_id))
    raw_summary = await client.get(_summary_key(session_id))

    messages: list[BaseMessage] = []
    if raw_messages:
        messages = messages_from_dict(json.loads(raw_messages))

    summary: str = raw_summary or ""
    return messages, summary


async def save_history(
    session_id: str,
    messages: list[BaseMessage],
    summary: str = "",
) -> None:
    client = get_client()
    ttl = settings.session_ttl_seconds
    await client.set(
        _messages_key(session_id),
        json.dumps(messages_to_dict(messages)),
        ex=ttl,
    )
    if summary:
        await client.set(_summary_key(session_id), summary, ex=ttl)


async def delete_session(session_id: str) -> None:
    client = get_client()
    await client.delete(_messages_key(session_id), _summary_key(session_id))


async def check_rate_limit(ip: str, limit: int, window_seconds: int) -> bool:
    """Returns True if the request is within the rate limit, False if exceeded."""
    client = get_client()
    key = f"ratelimit:{ip}"
    count = await client.incr(key)
    if count == 1:
        await client.expire(key, window_seconds)
    return count <= limit


async def close() -> None:
    global _client
    if _client:
        await _client.aclose()
        _client = None
