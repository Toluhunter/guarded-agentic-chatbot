import asyncio

from phoenix.client import AsyncClient

from app.agents.chat.nodes import input_guard
from evals.evaluators import blocked_as_expected


async def task(example: dict) -> dict:
    return await input_guard({"query": example["input"]["query"]})


async def main() -> None:
    client = AsyncClient()
    dataset = await client.datasets.get_dataset(dataset="guardrail-cases")
    await client.experiments.run_experiment(
        dataset=dataset,
        task=task,
        evaluators=[blocked_as_expected],
        experiment_name="guardrail-input-guard",
    )


if __name__ == "__main__":
    asyncio.run(main())
