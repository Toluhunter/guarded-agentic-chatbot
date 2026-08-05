import pytest

from app.services import providers


@pytest.fixture(autouse=True)
def _clear_provider_settings(monkeypatch):
    """Every provider field starts blank so each test controls exactly what's "configured"."""
    for field in [
        "llm_provider", "bedrock_model_id", "openai_api_key", "gemini_api_key", "ollama_base_url",
    ]:
        monkeypatch.setattr(providers.settings, field, "")
    monkeypatch.setattr(providers.settings, "llm_provider", "auto")


def test_explicit_override_wins_even_if_unconfigured():
    providers.settings.llm_provider = "gemini"
    assert providers.resolve_provider() == "gemini"


def test_auto_picks_bedrock_first():
    providers.settings.bedrock_model_id = "global.anthropic.claude-sonnet-4-6"
    providers.settings.openai_api_key = "sk-test"
    assert providers.resolve_provider() == "bedrock"


def test_auto_falls_through_to_openai():
    providers.settings.openai_api_key = "sk-test"
    providers.settings.gemini_api_key = "test-key"
    assert providers.resolve_provider() == "openai"


def test_auto_falls_through_to_gemini():
    providers.settings.gemini_api_key = "test-key"
    providers.settings.ollama_base_url = "http://localhost:11434"
    assert providers.resolve_provider() == "gemini"


def test_auto_falls_through_to_ollama():
    providers.settings.ollama_base_url = "http://localhost:11434"
    assert providers.resolve_provider() == "ollama"


def test_auto_raises_when_nothing_configured():
    with pytest.raises(RuntimeError):
        providers.resolve_provider()
