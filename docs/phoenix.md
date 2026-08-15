# Phoenix (LLM tracing)

This app traces every LLM call to a self-hosted [Arize Phoenix](https://arize.com/docs/phoenix)
instance: full prompts, responses, and guard verdicts, per node, grouped by conversation
session. This doc covers what's specific to this project: what a trace here actually looks
like, how to use that to understand a conversation, and how the data gets retained. For general
Phoenix concepts (the UI, spans, projects, evaluations), see
[Arize's own docs](https://arize.com/docs/phoenix). That's the authoritative source, and it'll
stay current as Phoenix evolves. This doc won't try to duplicate it.

## What a trace here actually looks like

Every message sent to `/ws/chat` produces one trace shaped like the graph itself:

```
input_guard → compaction_check → generate → tools → generate → output_guard
```

Each of those is its own span, so a single trace shows real detail: the guard's own LLM
call and its structured verdict, not just "the guard ran"; whether retrieval happened and
what it returned; and the final output guard's check on the generated response before it
went to the client. Here's a real one, a normal question ("What AWS certifications does
Tolu hold?") that passed both guards, called `search_knowledge_base`, and generated a
grounded answer:

![A real Phoenix trace of a guarded, tool-using conversation turn](images/phoenix-trace-example.png)

The `input_guard` span's own output is worth pointing out specifically:
`"blocked": false, "block_reason": ""`. That's the guard's actual verdict as structured
output, not an inferred pass/fail from whether generation happened. A blocked message
produces the same shape with `"blocked": true` and a `block_reason`, and the trace
tree stops at `input_guard`. `generate`/`tools`/`output_guard` never run at all, visible
proof the block happened before any model saw the injected content.

**Sessions**, not individual traces, are the useful unit for reviewing a conversation.
Phoenix's Sessions tab groups every trace by `session_id`, so a whole back-and-forth
shows up as one timeline instead of a flat list of unrelated spans. Filter or search by
session ID there rather than hunting through the Traces tab.

## Data retention

Traces live on EFS (`PHOENIX_WORKING_DIR`), surviving restarts. I set
[`PHOENIX_DEFAULT_RETENTION_POLICY_DAYS`](https://arize.com/docs/phoenix/settings/data-retention)
to `90` (both `docker-compose.yml` and `phoenix.tf`). An hourly sweep auto-deletes traces
older than that. It defaults to `0` (indefinite) if unset.

## A couple of things worth knowing

- **Debugging a false-positive block?** Go straight to that turn's `input_guard` span, not
  `generate`. The verdict and whatever reasoning came with it live there, and you'll see
  the exact input the guard evaluated (after the fast regex layer, before any model call).
- **Checking whether compaction happened?** The `compaction_check` span's output has
  `needs_compaction` and, once it fires, `history_summary`, the summarized-so-far state for
  that session.
- **Local dev uses the same Phoenix**, just with auth off by default (`PHOENIX_ENABLE_AUTH`
  unset in `docker-compose.yml`) for lower daily-dev friction. Traces look identical either
  way.
