import unittest
from unittest.mock import AsyncMock
from uuid import uuid4

from app.extraction_retry import extract_with_one_correction
from app.validation import (
    ContractValidationError,
    normalize_canonical_key,
    normalize_mutation_payloads,
    validate_companion_bounds,
    validate_mutation_payloads,
    validate_user_isolation,
)


class ValidationTests(unittest.TestCase):
    def test_canonical_key_normalization(self):
        self.assertEqual(
            normalize_canonical_key("focusSessionDurationPreference"),
            "focus_session_duration_preference",
        )
        self.assertEqual(
            normalize_canonical_key(" Preference.Focus Duration "),
            "preference_focus_duration",
        )
        payloads = [{"canonicalKey": "preferred-focus-duration"}, {"canonicalKey": None}]
        normalize_mutation_payloads(payloads)
        self.assertEqual(payloads[0]["canonicalKey"], "preferred_focus_duration")
        self.assertIsNone(payloads[1]["canonicalKey"])

    def test_user_isolation_requires_header_and_matching_body(self):
        user_id = str(uuid4())
        self.assertEqual(
            validate_user_isolation(user_id, user_id, frozenset([user_id])),
            user_id,
        )
        with self.assertRaises(ContractValidationError) as missing:
            validate_user_isolation(None, None, frozenset())
        self.assertEqual(missing.exception.code, "missing_user")

        with self.assertRaises(ContractValidationError) as mismatch:
            validate_user_isolation(user_id, str(uuid4()), frozenset())
        self.assertEqual(mismatch.exception.code, "user_mismatch")

    def test_context_bounds(self):
        validate_companion_bounds(
            recent_turn_count=2,
            memory_count=2,
            max_recent_turns=4,
            max_memory_context_items=4,
        )
        with self.assertRaises(ContractValidationError) as error:
            validate_companion_bounds(
                recent_turn_count=5,
                memory_count=2,
                max_recent_turns=4,
                max_memory_context_items=4,
            )
        self.assertEqual(error.exception.code, "too_many_recent_turns")

    def test_mutation_validation_rejects_unknown_evidence_and_bad_interval(self):
        event_id = str(uuid4())
        target_id = str(uuid4())
        validate_mutation_payloads(
            [
                {
                    "operation": "APPEND",
                    "canonicalKey": "preferred_focus_duration",
                    "kind": "preference",
                    "assertion": "The user prefers short focus sessions.",
                    "confidence": 0.8,
                    "validFrom": "2026-07-15T00:00:00+00:00",
                    "validUntil": None,
                    "evidenceIDs": [event_id],
                    "sensitivity": "low",
                }
            ],
            event_ids={event_id},
            conflicting_memory_ids={target_id},
        )

        with self.assertRaises(ContractValidationError) as unknown:
            validate_mutation_payloads(
                [
                    {
                        "operation": "APPEND",
                        "canonicalKey": "preferred_focus_duration",
                        "kind": "preference",
                        "assertion": "The user prefers short focus sessions.",
                        "confidence": 0.8,
                        "evidenceIDs": [str(uuid4())],
                    }
                ],
                event_ids={event_id},
                conflicting_memory_ids={target_id},
            )
        self.assertEqual(unknown.exception.code, "unknown_evidence")

        with self.assertRaises(ContractValidationError) as interval:
            validate_mutation_payloads(
                [
                    {
                        "operation": "APPEND",
                        "canonicalKey": "preferred_focus_duration",
                        "kind": "preference",
                        "assertion": "The user prefers short focus sessions.",
                        "confidence": 0.8,
                        "validFrom": "2026-07-15T00:00:00+00:00",
                        "validUntil": "2026-07-15T00:00:00+00:00",
                        "evidenceIDs": [event_id],
                    }
                ],
                event_ids={event_id},
                conflicting_memory_ids={target_id},
            )
        self.assertEqual(interval.exception.code, "invalid_interval")

    def test_target_operations_require_a_provided_conflicting_memory(self):
        event_id = str(uuid4())
        with self.assertRaises(ContractValidationError) as missing:
            validate_mutation_payloads(
                [
                    {
                        "operation": "MERGE",
                        "targetMemoryID": None,
                        "evidenceIDs": [event_id],
                    }
                ],
                event_ids={event_id},
                conflicting_memory_ids=set(),
            )
        self.assertEqual(missing.exception.code, "missing_target")

        with self.assertRaises(ContractValidationError) as unknown:
            validate_mutation_payloads(
                [
                    {
                        "operation": "MERGE",
                        "targetMemoryID": str(uuid4()),
                        "evidenceIDs": [event_id],
                    }
                ],
                event_ids={event_id},
                conflicting_memory_ids=set(),
            )
        self.assertEqual(unknown.exception.code, "unknown_target")


class ExtractionRetryTests(unittest.IsolatedAsyncioTestCase):
    async def test_contract_failure_is_corrected_once(self):
        extract = AsyncMock(side_effect=["invalid", "corrected"])

        def validate(value):
            if value == "invalid":
                raise ContractValidationError(
                    "missing_target",
                    "MERGE requires targetMemoryID.",
                )
            return value

        result = await extract_with_one_correction(extract, validate)

        self.assertEqual(result, "corrected")
        self.assertEqual(extract.await_count, 2)
        self.assertIsNone(extract.await_args_list[0].args[0])
        self.assertEqual(
            extract.await_args_list[1].args[0],
            "missing_target: MERGE requires targetMemoryID.",
        )

    async def test_valid_first_response_is_not_retried(self):
        extract = AsyncMock(return_value="valid")

        result = await extract_with_one_correction(extract, lambda value: value)

        self.assertEqual(result, "valid")
        extract.assert_awaited_once_with(None)


if __name__ == "__main__":
    unittest.main()
