from __future__ import annotations

from datetime import datetime, timezone
import re
from typing import Any
from uuid import UUID


ALLOWED_OPERATIONS = {"IGNORE", "APPEND", "MERGE", "REPLACE", "EXPIRE", "DELETE"}
ALLOWED_KINDS = {
    "preference",
    "goal",
    "productivityPattern",
    "personalContext",
    "sharedMilestone",
    "conversation",
}
ALLOWED_SENSITIVITIES = {"low", "moderate", "high", "restricted"}
WRITE_OPERATIONS = {"APPEND", "MERGE", "REPLACE", "EXPIRE", "DELETE"}
CREATE_OPERATIONS = {"APPEND", "REPLACE"}
TARGET_OPERATIONS = {"MERGE", "REPLACE", "EXPIRE", "DELETE"}


class ContractValidationError(ValueError):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def normalize_canonical_key(value: str) -> str:
    """Convert model-generated keys to the repository's lower_snake_case format."""
    with_word_boundaries = re.sub(r"(.)([A-Z][a-z]+)", r"\1_\2", value.strip())
    with_acronym_boundaries = re.sub(
        r"([a-z0-9])([A-Z])",
        r"\1_\2",
        with_word_boundaries,
    )
    normalized = re.sub(r"[^a-zA-Z0-9]+", "_", with_acronym_boundaries)
    return normalized.strip("_").lower()


def normalize_mutation_payloads(mutations: list[dict[str, Any]]) -> None:
    for mutation in mutations:
        canonical_key = mutation.get("canonicalKey")
        if isinstance(canonical_key, str):
            mutation["canonicalKey"] = normalize_canonical_key(canonical_key)


def validate_user_isolation(
    header_user_id: str | None,
    body_user_id: UUID | str | None,
    allowed_user_ids: set[str] | frozenset[str],
) -> str:
    if not header_user_id:
        raise ContractValidationError("missing_user", "X-CyberPaw-User-ID is required.")
    normalized = header_user_id.lower()
    if body_user_id is not None and str(body_user_id).lower() != normalized:
        raise ContractValidationError("user_mismatch", "Header user ID does not match request body.")
    if allowed_user_ids and normalized not in allowed_user_ids:
        raise ContractValidationError("user_not_allowed", "User is not allowed for this backend.")
    return normalized


def validate_companion_bounds(
    recent_turn_count: int,
    memory_count: int,
    max_recent_turns: int,
    max_memory_context_items: int,
) -> None:
    if recent_turn_count > max_recent_turns:
        raise ContractValidationError("too_many_recent_turns", "Recent turn context exceeds server limit.")
    if memory_count > max_memory_context_items:
        raise ContractValidationError("too_many_memories", "Memory context exceeds server limit.")


def validate_event_bounds(event_count: int, max_events: int) -> None:
    if event_count > max_events:
        raise ContractValidationError("too_many_events", "Extraction event count exceeds server limit.")


def validate_task_decomposition_payloads(
    subtasks: list[dict[str, Any]],
    max_subtasks: int,
    current_timestamp: datetime,
    final_deadline: datetime,
) -> None:
    if _utc(final_deadline) <= _utc(current_timestamp):
        raise ContractValidationError(
            "invalid_deadline",
            "The final deadline must be later than currentTimestamp.",
        )
    if not 2 <= len(subtasks) <= max_subtasks:
        raise ContractValidationError(
            "invalid_subtask_count",
            f"Return between 2 and {max_subtasks} subtasks.",
        )

    normalized_titles: set[str] = set()
    previous_deadline = _utc(current_timestamp)
    for index, subtask in enumerate(subtasks):
        title = str(subtask.get("title", "")).strip()
        description = str(subtask.get("description", "")).strip()
        if not title:
            raise ContractValidationError("missing_title", f"Subtask {index + 1} needs a title.")
        if not description:
            raise ContractValidationError(
                "missing_description",
                f"Subtask {index + 1} needs a description.",
            )

        normalized_title = re.sub(r"\s+", " ", title).casefold()
        if normalized_title in normalized_titles:
            raise ContractValidationError(
                "duplicate_subtask",
                f"Subtask title is repeated: {title}",
            )
        normalized_titles.add(normalized_title)

        suggested_deadline = subtask.get("suggestedDeadline")
        if not isinstance(suggested_deadline, datetime):
            raise ContractValidationError(
                "invalid_subtask_deadline",
                f"Subtask {index + 1} needs an ISO-8601 suggestedDeadline.",
            )
        normalized_deadline = _utc(suggested_deadline)
        if normalized_deadline <= _utc(current_timestamp):
            raise ContractValidationError(
                "expired_subtask_deadline",
                f"Subtask {index + 1} must have a future deadline.",
            )
        if normalized_deadline > _utc(final_deadline):
            raise ContractValidationError(
                "subtask_after_final_deadline",
                f"Subtask {index + 1} exceeds the final deadline.",
            )
        if normalized_deadline < previous_deadline:
            raise ContractValidationError(
                "nonsequential_deadline",
                "Suggested deadlines must not decrease across the ordered subtasks.",
            )
        previous_deadline = normalized_deadline


def validate_mutation_payloads(
    mutations: list[dict[str, Any]],
    event_ids: set[str],
    conflicting_memory_ids: set[str],
) -> None:
    for mutation in mutations:
        operation = str(mutation.get("operation", "")).upper()
        if operation not in ALLOWED_OPERATIONS:
            raise ContractValidationError("unsupported_operation", f"Unsupported operation: {operation}")

        evidence_ids = [str(item) for item in mutation.get("evidenceIDs", [])]
        if operation in WRITE_OPERATIONS and not evidence_ids:
            raise ContractValidationError("missing_evidence", f"{operation} requires evidence IDs.")
        unknown = [item for item in evidence_ids if item not in event_ids]
        if unknown:
            raise ContractValidationError("unknown_evidence", f"Unknown evidence ID: {unknown[0]}")

        target = mutation.get("targetMemoryID")
        if operation in TARGET_OPERATIONS and not target:
            raise ContractValidationError("missing_target", f"{operation} requires targetMemoryID.")
        if target and str(target) not in conflicting_memory_ids:
            raise ContractValidationError("unknown_target", f"Unknown target memory ID: {target}")

        if operation in CREATE_OPERATIONS:
            _require_non_empty(mutation, "canonicalKey", operation)
            _require_non_empty(mutation, "assertion", operation)
            kind = _require_non_empty(mutation, "kind", operation)
            if kind not in ALLOWED_KINDS:
                raise ContractValidationError("unknown_kind", f"Unknown memory kind: {kind}")
            sensitivity = mutation.get("sensitivity")
            if sensitivity is not None and sensitivity not in ALLOWED_SENSITIVITIES:
                raise ContractValidationError("unknown_sensitivity", f"Unknown sensitivity: {sensitivity}")
            confidence = mutation.get("confidence")
            if confidence is None or not isinstance(confidence, (int, float)) or not 0 <= confidence <= 1:
                raise ContractValidationError("invalid_confidence", "Confidence must be between 0 and 1.")

        _validate_interval(mutation.get("validFrom"), mutation.get("validUntil"))


def _require_non_empty(mutation: dict[str, Any], key: str, operation: str) -> str:
    value = mutation.get(key)
    if not isinstance(value, str) or not value.strip():
        raise ContractValidationError("missing_field", f"{operation} requires {key}.")
    return value


def _validate_interval(valid_from: Any, valid_until: Any) -> None:
    if not valid_from or not valid_until:
        return
    start = _parse_datetime(str(valid_from))
    end = _parse_datetime(str(valid_until))
    if end <= start:
        raise ContractValidationError("invalid_interval", "validUntil must be later than validFrom.")


def _parse_datetime(value: str) -> datetime:
    normalized = value.replace("Z", "+00:00")
    return datetime.fromisoformat(normalized)


def _utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)
