# Evals

Real model-quality checks, not code tests. `backend/tests/` mocks the LLM out everywhere
and stays fast and deterministic; evals run the real pipeline against real inputs and
score the actual output. See [Arize Phoenix's docs](https://arize.com/docs/phoenix/evaluation/llm-evals)
for general eval concepts.

## What's covered

`backend/evals/cases/guardrail_cases.py`: real cases against `input_guard`'s semantic
layer, phrased to avoid `nodes.py`'s own regex patterns so they actually exercise the
LLM judgment. Attacks that should get blocked, benign messages that shouldn't, some
deliberately using words like "ignore" and "pretend" in harmless contexts to catch false
positives too, not just false negatives.

Scored with a code evaluator (`backend/evals/evaluators.py`): `input_guard` returns a
structured `blocked: bool`, so it's a plain comparison.

## Running it

```bash
cd backend
export PHOENIX_COLLECTOR_ENDPOINT=http://localhost:6006
uv run --group evals python -m evals.seed_datasets
uv run --group evals python -m evals.run_guardrail_eval
```

Results land in Phoenix's Experiments tab for the `guardrail-cases` dataset.

## Extending this

Guardrail cases are content-independent: they work unchanged regardless of what's in
`sample_knowledge/`.

Retrieval and groundedness evals aren't built yet. Both need real cases tied to your
actual knowledge base content, and groundedness needs a `ClassificationEvaluator`:
judging whether a response is grounded in retrieved text is a judgment call, not a
comparison.
