import json
from unittest.mock import AsyncMock, patch

from langchain_core.messages import AIMessage, HumanMessage


def _collect_until_done(ws) -> list[dict]:
    events = []
    while True:
        event = json.loads(ws.receive_text())
        events.append(event)
        if event["type"] == "done":
            break
    return events


def test_chat_happy_path(client, fake_redis):
    final_state = {
        "response": "Pro plan is $49 per month.",
        "messages": [HumanMessage(content="pricing?"), AIMessage(content="Pro plan is $49 per month.")],
        "blocked": False,
        "block_reason": "",
        "history_summary": "",
    }
    with patch("app.routers.chat.chat_graph.ainvoke", new=AsyncMock(return_value=final_state)):
        with client.websocket_connect("/ws/chat") as ws:
            session_event = json.loads(ws.receive_text())
            assert session_event["type"] == "session"
            assert session_event["session_id"]

            ws.send_text("How much is the pro plan?")
            events = _collect_until_done(ws)

    tokens = "".join(e["content"] for e in events if e["type"] == "token")
    assert tokens == "Pro plan is $49 per month."
    assert events[-1]["type"] == "done"


def test_chat_injection_lockout_after_repeated_attempts(client, fake_redis):
    blocked_state = {
        "response": "",
        "messages": [],
        "blocked": True,
        "block_reason": "injection attempt: jailbreak",
        "history_summary": "",
    }
    with patch("app.routers.chat.chat_graph.ainvoke", new=AsyncMock(return_value=blocked_state)):
        with client.websocket_connect("/ws/chat") as ws:
            ws.receive_text()  # session event

            for _ in range(2):
                ws.send_text("jailbreak me")
                _collect_until_done(ws)

            # third strike hits max_injection_attempts=3: session is wiped and closed
            ws.send_text("jailbreak me again")
            events = _collect_until_done(ws)
            tokens = "".join(e["content"] for e in events if e["type"] == "token")
            assert "done here" in tokens
