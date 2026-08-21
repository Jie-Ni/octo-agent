"""Protocol-boundary tests for the public LLM judge helper."""

from inference.judge_llm import find_missing_sample_ids, get_context, select_judge_text


def test_complete_mode_does_not_truncate() -> None:
    text = "evidence" * 1000
    assert select_judge_text(text, "complete", 10) == text


def test_fixed_mode_uses_declared_limit() -> None:
    text = "evidence" * 1000
    assert select_judge_text(text, "fixed", 10) == text[:10]


def test_toolbench_registry_is_serialized_as_context() -> None:
    sample = {
        "context": "",
        "available_tools": [{"tool_name": "SQUAKE", "api_name": "Projects"}],
    }
    context = get_context(sample)
    assert "SQUAKE" in context
    assert "Projects" in context


def test_missing_dataset_ids_are_reported() -> None:
    records = [{"sample_id": "present"}, {"sample_id": "missing"}]
    dataset = {"present": {"sample_id": "present"}}
    assert find_missing_sample_ids(records, dataset) == ["missing"]
