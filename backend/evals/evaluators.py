from phoenix.evals import create_evaluator


@create_evaluator(name="blocked-as-expected", kind="code")
def blocked_as_expected(output: dict, expected: dict) -> bool:
    return output["blocked"] == expected["expected_blocked"]
