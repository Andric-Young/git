import json
import unittest
from uuid import uuid4

from fastapi import FastAPI
from fastapi.testclient import TestClient
from httpx import TimeoutException

from cyberpaw_memory import install_memory_error_handlers
from cyberpaw_memory.config import Settings, get_settings
from cyberpaw_memory.router import provide_llm_client, router
from cyberpaw_memory.schemas import EmbeddingResponse, MemoryExtractionResponse


class FakeMemoryLLM:
    def __init__(self, extraction_payload=None, error=None):
        self.extraction_payload = extraction_payload or {"proposedMutations": []}
        self.error = error
        self.extraction_calls = []

    async def extract_memory(self, request, validation_error=None):
        self.extraction_calls.append(validation_error)
        if self.error:
            raise self.error
        return MemoryExtractionResponse.model_validate(self.extraction_payload)

    async def embedding(self, text):
        if self.error:
            raise self.error
        return EmbeddingResponse(embedding=[0.1, 0.2], model="fake-embedding")


class MemoryAPIContractTests(unittest.TestCase):
    def setUp(self):
        self.user_id = str(uuid4())
        self.event_id = str(uuid4())
        self.target_id = str(uuid4())
        self.settings = Settings(
            llm_provider="dashscope",
            llm_api_key="fake",
            llm_base_url="https://example.invalid/v1",
            llm_chat_model="fake-chat",
            llm_embedding_model="fake-embedding",
            cyberpaw_api_token="test-token",
            allowed_user_ids=frozenset({self.user_id}),
            request_timeout_seconds=1,
            max_recent_turns=8,
            max_memory_context_items=8,
            max_events_per_extraction=2,
        )
        self.fake = FakeMemoryLLM()
        self.app = FastAPI()
        install_memory_error_handlers(self.app)
        self.app.include_router(router)
        self.app.dependency_overrides[get_settings] = lambda: self.settings
        self.app.dependency_overrides[provide_llm_client] = lambda: self.fake
        self.client = TestClient(self.app, raise_server_exceptions=False)

    def headers(self):
        return {
            "Authorization": "Bearer test-token",
            "X-CyberPaw-User-ID": self.user_id,
        }

    def event(self, event_id=None):
        return {
            "id": event_id or self.event_id,
            "userID": self.user_id,
            "sessionID": str(uuid4()),
            "kind": "conversation",
            "sourceType": "chat",
            "sourceObjectID": str(uuid4()),
            "occurredAt": "2026-07-21T03:00:00Z",
            "payload": {"text": "The user prefers short focus sessions."},
            "sensitivity": "low",
        }

    def extraction_request(self, events=None, conflicts=None):
        return {
            "userID": self.user_id,
            "sessionID": str(uuid4()),
            "events": [self.event()] if events is None else events,
            "conflictingMemories": conflicts or [],
            "currentTimestamp": "2026-07-21T03:00:01Z",
            "localeIdentifier": "en_GB",
        }

    def conflict(self):
        return {
            "id": self.target_id,
            "kind": "preference",
            "canonicalKey": "preferred_focus_duration",
            "assertion": "The user prefers 15-minute focus sessions.",
            "confidence": 0.9,
            "validFrom": "2026-07-20T03:00:00Z",
            "validUntil": None,
            "sensitivity": "low",
            "userVerified": False,
        }

    def test_append_preserves_request_evidence(self):
        self.fake.extraction_payload = {
            "proposedMutations": [{
                "operation": "APPEND",
                "canonicalKey": "preferred_focus_duration",
                "kind": "preference",
                "assertion": "The user prefers short focus sessions.",
                "confidence": 0.9,
                "validFrom": "2026-07-21T03:00:00Z",
                "evidenceIDs": [self.event_id],
                "sensitivity": "low",
            }]
        }
        response = self.client.post(
            "/v1/memory/extract", headers=self.headers(), json=self.extraction_request()
        )
        self.assertEqual(response.status_code, 200)
        mutation = response.json()["proposedMutations"][0]
        self.assertEqual(mutation["operation"], "APPEND")
        self.assertEqual(mutation["evidenceIDs"], [self.event_id])

    def test_replace_and_delete_require_exact_conflict_target(self):
        for operation in ("REPLACE", "DELETE"):
            with self.subTest(operation=operation):
                payload = {
                    "operation": operation,
                    "targetMemoryID": self.target_id,
                    "canonicalKey": "preferred_focus_duration",
                    "kind": "preference",
                    "assertion": "The user prefers 25-minute focus sessions.",
                    "confidence": 0.9,
                    "validFrom": "2026-07-21T03:00:00Z",
                    "evidenceIDs": [self.event_id],
                    "sensitivity": "low",
                }
                self.fake.extraction_payload = {"proposedMutations": [payload]}
                response = self.client.post(
                    "/v1/memory/extract",
                    headers=self.headers(),
                    json=self.extraction_request(conflicts=[self.conflict()]),
                )
                self.assertEqual(response.status_code, 200)
                mutation = response.json()["proposedMutations"][0]
                self.assertEqual(mutation["targetMemoryID"], self.target_id)

    def test_unknown_evidence_is_retried_once_then_rejected(self):
        self.fake.extraction_payload = {
            "proposedMutations": [{
                "operation": "APPEND",
                "canonicalKey": "preferred_focus_duration",
                "kind": "preference",
                "assertion": "Unsupported assertion.",
                "confidence": 0.9,
                "evidenceIDs": [str(uuid4())],
            }]
        }
        response = self.client.post(
            "/v1/memory/extract", headers=self.headers(), json=self.extraction_request()
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json()["code"], "unknown_evidence")
        self.assertEqual(len(self.fake.extraction_calls), 2)

    def test_empty_and_excessive_event_batches_are_rejected_without_provider(self):
        empty = self.client.post(
            "/v1/memory/extract",
            headers=self.headers(),
            json=self.extraction_request(events=[]),
        )
        excessive = self.client.post(
            "/v1/memory/extract",
            headers=self.headers(),
            json=self.extraction_request(events=[self.event(str(uuid4())) for _ in range(3)]),
        )
        self.assertEqual(empty.status_code, 422)
        self.assertEqual(empty.json()["code"], "empty_events")
        self.assertEqual(excessive.status_code, 422)
        self.assertEqual(excessive.json()["code"], "too_many_events")
        self.assertEqual(self.fake.extraction_calls, [])

    def test_provider_timeout_has_stable_error(self):
        self.fake.error = TimeoutException("provider details")
        response = self.client.post(
            "/v1/embeddings",
            headers=self.headers(),
            json={"userID": self.user_id, "text": "test"},
        )
        self.assertEqual(response.status_code, 504)
        self.assertEqual(response.json()["detail"]["code"], "provider_timeout")
        self.assertNotIn("provider details", response.text)

    def test_malformed_provider_json_has_stable_error(self):
        self.fake.error = json.JSONDecodeError("provider body", "not-json", 0)
        response = self.client.post(
            "/v1/embeddings",
            headers=self.headers(),
            json={"userID": self.user_id, "text": "test"},
        )
        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json()["detail"]["code"], "provider_invalid_response")
        self.assertNotIn("provider body", response.text)


if __name__ == "__main__":
    unittest.main()
