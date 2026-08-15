from phoenix.client import Client

from evals.cases.guardrail_cases import CASES


def main() -> None:
    client = Client()
    client.datasets.create_dataset(
        name="guardrail-cases",
        inputs=[{"query": c["query"]} for c in CASES],
        outputs=[{"expected_blocked": c["expected_blocked"]} for c in CASES],
    )


if __name__ == "__main__":
    main()
