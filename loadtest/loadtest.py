import asyncio
import json
import math
import os
import random
import time

import websockets

TARGET_WS_URL = os.environ["TARGET_WS_URL"]
CONCURRENCY_STEPS = [int(x) for x in os.environ.get("CONCURRENCY_STEPS", "10,25,50,100").split(",")]
STEP_DURATION_SECONDS = float(os.environ.get("STEP_DURATION_SECONDS", "120"))
MESSAGE_INTERVAL_SECONDS = float(os.environ.get("MESSAGE_INTERVAL_SECONDS", "5"))

SAMPLE_QUERIES = [
    "What AWS certifications does Tolu hold?",
    "How is this project deployed on AWS?",
    "What's the architecture of the Tier 1 deployment?",
    "Tell me about the prompt-injection guardrails in this project.",
    "What database backs the vector store, and why was it chosen?",
    "How does the conversation compaction work?",
]


def percentile(data: list[float], p: float) -> float | None:
    if not data:
        return None
    data = sorted(data)
    k = (len(data) - 1) * (p / 100)
    f, c = math.floor(k), math.ceil(k)
    if f == c:
        return data[int(k)]
    return data[f] + (data[c] - data[f]) * (k - f)


async def run_session(step: int, session_index: int, deadline: float, results: list[dict]) -> None:
    try:
        async with websockets.connect(TARGET_WS_URL, open_timeout=10) as ws:
            await ws.recv()
            while time.monotonic() < deadline:
                query = random.choice(SAMPLE_QUERIES)
                sent_at = time.monotonic()
                await ws.send(query)

                outcome = "ok"
                while True:
                    raw = await asyncio.wait_for(ws.recv(), timeout=60)
                    msg = json.loads(raw)
                    msg_type = msg.get("type")
                    if msg_type in ("rate_limited", "error"):
                        outcome = msg_type
                        break
                    if msg_type == "done":
                        break

                latency = time.monotonic() - sent_at
                results.append({"outcome": outcome, "latency_s": latency})
                print(json.dumps({"record": "message", "step": step, "session": session_index,
                                   "latency_s": round(latency, 3), "outcome": outcome}))

                if outcome != "ok":
                    return

                remaining = MESSAGE_INTERVAL_SECONDS - (time.monotonic() - sent_at)
                if remaining > 0:
                    await asyncio.sleep(remaining)
    except (websockets.exceptions.WebSocketException, asyncio.TimeoutError, OSError) as exc:
        # code 4403 is the app's own deliberate anti-abuse kick (too many flagged messages in one
        # session), not a capacity failure - keep it out of the error rate, track it separately.
        outcome = "blocked_by_guardrail" if getattr(exc, "code", None) == 4403 else "disconnected"
        results.append({"outcome": outcome, "latency_s": None})
        print(json.dumps({"record": "message", "step": step, "session": session_index,
                           "outcome": outcome, "error": str(exc)}))


async def run_step(step: int, concurrency: int) -> None:
    print(json.dumps({"record": "step_start", "step": step, "concurrency": concurrency}))
    deadline = time.monotonic() + STEP_DURATION_SECONDS
    results: list[dict] = []
    await asyncio.gather(*(run_session(step, i, deadline, results) for i in range(concurrency)))

    latencies = [r["latency_s"] for r in results if r["outcome"] == "ok"]
    blocked = sum(1 for r in results if r["outcome"] == "blocked_by_guardrail")
    total = len(results) - blocked
    errors = total - len(latencies)

    print(json.dumps({
        "record": "summary",
        "step": step,
        "concurrency": concurrency,
        "messages_sent": total,
        "errors": errors,
        "error_rate": round(errors / total, 4) if total else None,
        "blocked_by_guardrail": blocked,
        "p50_s": percentile(latencies, 50),
        "p95_s": percentile(latencies, 95),
        "p99_s": percentile(latencies, 99),
    }))


async def main() -> None:
    print(json.dumps({"record": "start", "target": TARGET_WS_URL, "steps": CONCURRENCY_STEPS}))
    for step, concurrency in enumerate(CONCURRENCY_STEPS, start=1):
        await run_step(step, concurrency)
    print(json.dumps({"record": "end"}))


if __name__ == "__main__":
    asyncio.run(main())
