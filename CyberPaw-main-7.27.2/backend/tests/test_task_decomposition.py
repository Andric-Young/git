import unittest
from uuid import uuid4

from fastapi import FastAPI
from fastapi.testclient import TestClient

from cyberpaw_memory import install_memory_error_handlers
from cyberpaw_memory.config import Settings, get_settings
from cyberpaw_memory.router import provide_llm_client, router
from cyberpaw_memory.schemas import TaskDecompositionResponse


class FakeTaskDecompositionClient:
    def __init__(self, responses):
        self.responses = list(responses)
        self.validation_errors = []

    async def decompose_task(self, request, validation_error=None):
        self.validation_errors.append(validation_error)
        return self.responses.pop(0)


class TaskDecompositionEndpointTests(unittest.TestCase):
    def setUp(self):
        self.user_id = str(uuid4())
        self.token = "test-backend-token"
        self.settings = Settings(
            llm_provider="dashscope",
            llm_api_key="test-key",
            llm_base_url="https://example.invalid/v1",
            llm_chat_model="qwen-plus",
            llm_embedding_model="text-embedding-v4",
            cyberpaw_api_token=self.token,
            allowed_user_ids=frozenset({self.user_id}),
            request_timeout_seconds=20,
            max_recent_turns=8,
            max_memory_context_items=8,
            max_events_per_extraction=20,
        )
        self.app = FastAPI()
        install_memory_error_handlers(self.app)
        self.app.include_router(router)
        self.app.dependency_overrides[get_settings] = lambda: self.settings

    def tearDown(self):
        self.app.dependency_overrides.clear()

    def payload(self):
        return {
            "userID": self.user_id,
            "goal": "Finish the final project report",
            "deadline": "2026-08-04T12:00:00Z",
            "priority": "high",
            "maxSubtasks": 4,
            "currentTimestamp": "2026-08-01T09:00:00Z",
            "localeIdentifier": "en_GB",
        }

    def headers(self, user_id=None):
        return {
            "Authorization": f"Bearer {self.token}",
            "X-CyberPaw-User-ID": user_id or self.user_id,
        }

    @staticmethod
    def valid_response():
        return TaskDecompositionResponse.model_validate(
            {
                "goal": "Finish the final project report",
                "subtasks": [
                    {
                        "title": "Confirm the report outline",
                        "description": "List the required sections and assign their content.",
                        "suggestedDeadline": "2026-08-01T18:00:00Z",
                        "priority": "high",
                        "rationale": "The outline defines the remaining writing work.",
                    },
                    {
                        "title": "Draft the remaining sections",
                        "description": "Write complete drafts for every unfinished section.",
                        "suggestedDeadline": "2026-08-03T12:00:00Z",
                        "priority": "high",
                        "rationale": "A complete draft leaves time for revision.",
                    },
                    {
                        "title": "Revise and submit the report",
                        "description": "Check evidence, formatting, and references before submission.",
                        "suggestedDeadline": "2026-08-04T12:00:00Z",
                        "priority": "high",
                        "rationale": "The final pass prepares the report for submission.",
                    },
                ],
            }
        )

    def test_returns_validated_task_breakdown(self):
        provider = FakeTaskDecompositionClient([self.valid_response()])
        self.app.dependency_overrides[provide_llm_client] = lambda: provider
        response = TestClient(self.app).post(
            "/v1/tasks/decompose",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["goal"], self.payload()["goal"])
        self.assertEqual(len(body["subtasks"]), 3)
        self.assertEqual(body["subtasks"][0]["priority"], "high")
        self.assertEqual(provider.validation_errors, [None])

    def test_retries_once_when_model_repeats_a_title(self):
        invalid = TaskDecompositionResponse.model_validate(
            {
                "goal": "Finish the final project report",
                "subtasks": [
                    {
                        "title": "Write report",
                        "description": "Draft the report.",
                        "suggestedDeadline": "2026-08-02T12:00:00Z",
                        "priority": "high",
                    },
                    {
                        "title": "Write report",
                        "description": "Finish the report.",
                        "suggestedDeadline": "2026-08-03T12:00:00Z",
                        "priority": "high",
                    },
                ],
            }
        )
        provider = FakeTaskDecompositionClient([invalid, self.valid_response()])
        self.app.dependency_overrides[provide_llm_client] = lambda: provider

        response = TestClient(self.app).post(
            "/v1/tasks/decompose",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(provider.validation_errors), 2)
        self.assertIn("duplicate_subtask", provider.validation_errors[1])

    def test_rejects_user_id_mismatch_before_provider_call(self):
        provider = FakeTaskDecompositionClient([self.valid_response()])
        self.app.dependency_overrides[provide_llm_client] = lambda: provider

        response = TestClient(self.app).post(
            "/v1/tasks/decompose",
            headers=self.headers(user_id=str(uuid4())),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["detail"]["code"], "user_mismatch")
        self.assertEqual(provider.validation_errors, [])

    def test_rejects_invalid_requested_subtask_count(self):
        provider = FakeTaskDecompositionClient([self.valid_response()])
        self.app.dependency_overrides[provide_llm_client] = lambda: provider
        payload = self.payload()
        payload["maxSubtasks"] = 9

        response = TestClient(self.app).post(
            "/v1/tasks/decompose",
            headers=self.headers(),
            json=payload,
        )

        self.assertEqual(response.status_code, 422)
        self.assertEqual(provider.validation_errors, [])


if __name__ == "__main__":
    unittest.main()
