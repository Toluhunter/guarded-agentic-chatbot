from unittest.mock import AsyncMock, patch

from app.agents.chat.tools import get_document, search_knowledge_base


async def test_search_knowledge_base_shapes_results():
    fake_matches = [
        {"document_id": "abc123", "title": "Pricing Faq", "snippet": "Pro plan is $49/month"},
    ]
    with patch("app.services.vectorstore.search_documents", new=AsyncMock(return_value=fake_matches)):
        result = await search_knowledge_base.ainvoke({"query": "how much does pro cost"})
        assert result == fake_matches


async def test_get_document_not_found():
    with patch("app.services.vectorstore.get_document", new=AsyncMock(return_value=None)):
        result = await get_document.ainvoke({"document_id": "missing"})
        assert result == {"error": "document not found"}


async def test_get_document_found():
    doc = {"document_id": "abc123", "title": "Pricing Faq", "content": "Full text here"}
    with patch("app.services.vectorstore.get_document", new=AsyncMock(return_value=doc)):
        result = await get_document.ainvoke({"document_id": "abc123"})
        assert result == doc
