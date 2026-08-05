from app.config import get_settings

settings = get_settings()

_PRIORITY = ["bedrock", "openai", "gemini", "ollama"]


def _is_configured(provider: str) -> bool:
    # bedrock_model_id stands in for "AWS credentials configured" since the actual credentials
    # come from boto3's own chain (env vars, SSO, or an ECS task role) and are never in Settings.
    if provider == "bedrock":
        return bool(settings.bedrock_model_id)
    if provider == "openai":
        return bool(settings.openai_api_key)
    if provider == "gemini":
        return bool(settings.gemini_api_key)
    if provider == "ollama":
        return bool(settings.ollama_base_url)
    return False


def resolve_provider() -> str:
    """Returns the explicit llm_provider override, or the first configured provider in order."""
    if settings.llm_provider != "auto":
        return settings.llm_provider
    for provider in _PRIORITY:
        if _is_configured(provider):
            return provider
    raise RuntimeError(
        "No LLM provider is configured. Set credentials for bedrock, openai, gemini, or ollama."
    )
