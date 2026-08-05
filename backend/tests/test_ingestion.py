from app.services.ingestion import _chunk_markdown


def test_chunk_markdown_splits_on_headers():
    text = (
        "# Getting Started\n\nIntro text.\n\n"
        "## Creating an account\n\nSign up details.\n\n"
        "## API keys\n\nKey details.\n"
    )
    chunks = _chunk_markdown(text, source_name="getting-started")

    assert len(chunks) == 3
    assert all(c.metadata["source"] == "getting-started" for c in chunks)
    assert "Creating an account" in chunks[1].page_content


def test_chunk_markdown_resplits_oversized_sections():
    huge_section = "# Big Section\n\n" + ("word " * 1000)
    chunks = _chunk_markdown(huge_section, source_name="big-doc")

    assert len(chunks) > 1
    assert all(len(c.page_content) <= 1200 for c in chunks)
