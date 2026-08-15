from app.services import vectorstore


async def test_add_and_search_document_round_trip():
    await vectorstore.add_document(
        document_id="test-doc-zebras",
        source="test-source",
        title="Zebras",
        full_content="Zebras are wild horses native to Africa, known for their black and white stripes.",
        chunks=["Zebras are wild horses native to Africa, known for their black and white stripes."],
    )

    results = await vectorstore.search_documents("striped African horses", k=3)

    assert any(r["document_id"] == "test-doc-zebras" for r in results)


async def test_get_document_returns_full_content():
    await vectorstore.add_document(
        document_id="test-doc-content",
        source="test-source",
        title="Test Document",
        full_content="Full content goes here.",
        chunks=["Full content goes here."],
    )

    doc = await vectorstore.get_document("test-doc-content")

    assert doc is not None
    assert doc["title"] == "Test Document"
    assert doc["content"] == "Full content goes here."


async def test_get_count_reflects_added_chunks():
    await vectorstore.add_document(
        document_id="test-doc-counting",
        source="test-source",
        title="Counting Test",
        full_content="one two three",
        chunks=["one", "two", "three"],
    )

    assert await vectorstore.get_count() == 3


async def test_delete_by_source_removes_documents():
    await vectorstore.add_document(
        document_id="test-doc-deleteme",
        source="delete-me-source",
        title="Temporary",
        full_content="This should get deleted.",
        chunks=["This should get deleted."],
    )

    await vectorstore.delete_by_source(["delete-me-source"])

    assert await vectorstore.get_document("test-doc-deleteme") is None
