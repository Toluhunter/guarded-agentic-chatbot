import pytest

from app.services import vectorstore


def test_table_names_known_providers():
    assert vectorstore._table_names("bedrock") == (
        "documents_bedrock", "chunks_bedrock", "chunks_bedrock_embedding_idx",
    )


def test_table_names_rejects_unknown_provider():
    """The allowlist check that keeps provider strings safe to interpolate into SQL."""
    with pytest.raises(ValueError):
        vectorstore._table_names("'; DROP TABLE chunks; --")
