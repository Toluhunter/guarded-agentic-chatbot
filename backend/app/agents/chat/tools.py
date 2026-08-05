from datetime import UTC, datetime

from langchain_core.tools import tool

from app.services import vectorstore


@tool
async def search_knowledge_base(query: str) -> list[dict]:
    """Search the knowledge base first, using a standalone query, not the user's literal wording."""
    matches = await vectorstore.search_documents(query, k=5)
    return [
        {"document_id": m["document_id"], "title": m["title"], "snippet": m["snippet"]}
        for m in matches
    ]


@tool
async def get_document(document_id: str) -> dict:
    """Fetch a document's full text by document_id, once search_knowledge_base has told you which one you need."""
    doc = await vectorstore.get_document(document_id)
    if doc is None:
        return {"error": "document not found"}
    return doc


@tool
def get_current_datetime() -> dict:
    """Return the current date and time in UTC, call this for anything date/time-relative instead of guessing."""
    now = datetime.now(UTC)
    return {
        "iso8601": now.isoformat(),
        "date": now.strftime("%Y-%m-%d"),
        "time_utc": now.strftime("%H:%M:%S"),
        "weekday": now.strftime("%A"),
    }
