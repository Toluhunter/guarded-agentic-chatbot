from unittest.mock import AsyncMock, MagicMock, patch

from langchain_core.messages import AIMessage, HumanMessage, ToolMessage

from app.agents.chat import nodes


def test_safe_recent_messages_no_extension_needed():
    messages = [HumanMessage(content=f"msg {i}") for i in range(10)]
    kept = nodes._safe_recent_messages(messages, min_keep=6)
    assert kept == messages[-6:]
    assert isinstance(kept[0], HumanMessage)


def test_safe_recent_messages_extends_past_tool_call_boundary():
    messages = [
        HumanMessage(content="q1"),
        AIMessage(content="", tool_calls=[{"name": "search", "args": {}, "id": "1"}]),
        ToolMessage(content="result", tool_call_id="1"),
        AIMessage(content="answer 1"),
        HumanMessage(content="q2"),
        AIMessage(content="", tool_calls=[{"name": "search", "args": {}, "id": "2"}]),
        ToolMessage(content="result", tool_call_id="2"),
        AIMessage(content="answer 2"),
    ]
    # A naive [-6:] slice would start at index 2, the orphaned ToolMessage.
    kept = nodes._safe_recent_messages(messages, min_keep=6)
    assert isinstance(kept[0], HumanMessage)
    assert kept[0] is messages[0]


async def test_summarize_history_includes_previous_summary_in_prompt():
    mock_llm = MagicMock()
    mock_llm.ainvoke = AsyncMock(return_value=AIMessage(content="new summary"))
    with patch.object(nodes, "_chat_llm", return_value=mock_llm):
        state = {
            "messages": [HumanMessage(content="hello")],
            "history_summary": "earlier fact: the user's name is Hunter",
        }
        result = await nodes.summarize_history(state)

    prompt_sent = mock_llm.ainvoke.call_args[0][0][0].content
    assert "earlier fact: the user's name is Hunter" in prompt_sent
    assert result["history_summary"] == "new summary"
