from langgraph.graph import END, START, StateGraph
from langgraph.prebuilt import ToolNode

from app.agents.chat.nodes import (
    compaction_check,
    generate,
    input_guard,
    output_guard,
    reject,
    summarize_history,
)
from app.agents.chat.state import ChatState
from app.agents.chat.tools import get_current_datetime, get_document, search_knowledge_base


def _route_after_input_guard(state: ChatState) -> str:
    return "reject" if state.get("blocked") else "compaction_check"


def _route_after_compaction(state: ChatState) -> str:
    return "summarize_history" if state.get("needs_compaction") else "generate"


def _route_after_output_guard(state: ChatState) -> str:
    return "reject" if state.get("blocked") else END


def _route_after_generate(state: ChatState) -> str:
    last = state["messages"][-1] if state.get("messages") else None
    if last and hasattr(last, "tool_calls") and last.tool_calls:
        return "tools"
    return "output_guard"


def build_graph() -> StateGraph:
    graph = StateGraph(ChatState)

    graph.add_node("input_guard", input_guard)
    graph.add_node("compaction_check", compaction_check)
    graph.add_node("summarize_history", summarize_history)
    graph.add_node("generate", generate)
    graph.add_node("tools", ToolNode([search_knowledge_base, get_document, get_current_datetime]))
    graph.add_node("output_guard", output_guard)
    graph.add_node("reject", reject)

    graph.add_edge(START, "input_guard")
    graph.add_conditional_edges("input_guard", _route_after_input_guard)
    graph.add_conditional_edges("compaction_check", _route_after_compaction)
    graph.add_edge("summarize_history", "generate")
    graph.add_conditional_edges("generate", _route_after_generate)
    graph.add_edge("tools", "generate")
    graph.add_conditional_edges("output_guard", _route_after_output_guard)
    graph.add_edge("reject", END)

    return graph.compile()


chat_graph = build_graph()
