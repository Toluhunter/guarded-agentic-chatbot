import json
import logging

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from langchain_core.messages import HumanMessage
from openinference.instrumentation import using_session

from app.agents.chat.graph import chat_graph
from app.config import get_settings
from app.services import history as history_service

logger = logging.getLogger(__name__)
router = APIRouter(tags=["chat"])
settings = get_settings()


@router.websocket("/ws/chat")
async def chat_endpoint(websocket: WebSocket) -> None:
    await websocket.accept()

    ip = websocket.client.host if websocket.client else "unknown"
    session_id_param = websocket.query_params.get("session_id")

    if session_id_param and await history_service.session_exists(session_id_param):
        session_id = session_id_param
    else:
        session_id = history_service.new_session_id()

    await websocket.send_text(json.dumps({"type": "session", "session_id": session_id}))

    messages, summary = await history_service.load_history(session_id)
    injection_count = 0

    try:
        while True:
            raw = await websocket.receive_text()
            query = raw.strip()

            if not query:
                continue

            allowed = await history_service.check_rate_limit(
                ip, settings.rate_limit_messages, settings.rate_limit_window_seconds
            )
            if not allowed:
                await websocket.send_text(json.dumps({"type": "rate_limited"}))
                await websocket.close(code=4029)
                return

            user_message = HumanMessage(content=query)
            current_messages = messages + [user_message]

            state = {
                "session_id": session_id,
                "messages": current_messages,
                "query": query,
                "response": "",
                "blocked": False,
                "block_reason": "",
                "needs_compaction": False,
                "history_summary": summary,
            }

            with using_session(session_id=session_id):
                final_state = await chat_graph.ainvoke(state)

            is_injection = (
                final_state.get("blocked")
                and "injection attempt" in final_state.get("block_reason", "")
            )
            if is_injection:
                injection_count += 1

            if is_injection and injection_count >= settings.max_injection_attempts:
                await history_service.delete_session(session_id)
                await websocket.send_text(
                    json.dumps({"type": "token", "content": "Alright, we're done here."})
                )
                await websocket.send_text(json.dumps({"type": "done"}))
                await websocket.close(code=4403)
                return

            response = final_state.get("response", "")
            await websocket.send_text(json.dumps({"type": "token", "content": response}))
            await websocket.send_text(json.dumps({"type": "done"}))

            messages = final_state.get("messages", current_messages)
            summary = final_state.get("history_summary", summary)
            await history_service.save_history(session_id, messages, summary)

    except WebSocketDisconnect:
        logger.info("session %s disconnected", session_id)
    except Exception:
        logger.exception("error in session %s", session_id)
        await websocket.send_text(
            json.dumps({"type": "error", "message": "There's a small issue right now. Please try again later."})
        )
