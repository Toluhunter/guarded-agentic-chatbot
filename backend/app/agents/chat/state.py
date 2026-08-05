from typing import Annotated

from langchain_core.messages import BaseMessage
from langgraph.graph.message import add_messages
from typing_extensions import TypedDict


class ChatState(TypedDict):
    session_id: str
    messages: Annotated[list[BaseMessage], add_messages]
    query: str
    response: str
    blocked: bool
    block_reason: str
    needs_compaction: bool
    history_summary: str
