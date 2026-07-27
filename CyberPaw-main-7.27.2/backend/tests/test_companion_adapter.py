import asyncio
import unittest
from types import SimpleNamespace
from uuid import uuid4

from fastapi import FastAPI
from fastapi.testclient import TestClient

from cyberpaw_memory import configure_companion_service, install_memory_error_handlers
from cyberpaw_memory.config import Settings, get_settings
from cyberpaw_memory.router import router


class FakeEmotionalChatService:
    def __init__(self, result=None, error=None):
        self.result = result or SimpleNamespace(
            reply="You can start with one small step.",
            suggested_pet_state="comforting",
        )
        self.error = error
        self.calls = []

    async def process(self, request, extra_context=None):
        self.calls.append((request, extra_context))
        if self.error:
            raise self.error
        return self.result


class Dumpable:
    def __init__(self, **values):
        self.__dict__.update(values)

    def model_dump(self, mode="json"):
        return dict(self.__dict__)


def dict_request_factory(**values):
    return values


class CompanionAdapterTests(unittest.TestCase):
    def setUp(self):
        self.user_id = str(uuid4())
        self.session_id = str(uuid4())
        self.token = "test-backend-token"
        self.settings = Settings(
            llm_provider="dashscope",
            llm_api_key="",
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
        self.service = FakeEmotionalChatService()
        self.app = FastAPI()
        install_memory_error_handlers(self.app)
        self.app.include_router(router)
        self.app.dependency_overrides[get_settings] = lambda: self.settings
        configure_companion_service(self.app, self.service, dict_request_factory)
        self.client = TestClient(self.app)

    def tearDown(self):
        self.app.dependency_overrides.clear()

    def payload(self):
        return {
            "userID": self.user_id,
            "sessionID": self.session_id,
            "userMessage": "I feel overwhelmed by my assignment.",
            "recentTurns": [
                {
                    "id": str(uuid4()),
                    "role": "user",
                    "text": "I have a deadline tomorrow.",
                    "createdAt": "2026-07-20T12:00:00Z",
                }
            ],
            "taskContext": {"task": "Write report"},
            "focusContext": {"active": False},
            "memoryContext": {
                "contract": "cyberpaw.memory-context.v1",
                "memories": [],
                "retrievalGeneratedAt": "2026-07-20T12:01:00Z",
                "estimatedTokenBudget": 120,
            },
            "currentTimestamp": "2026-07-20T12:02:00Z",
            "localeIdentifier": "en_GB",
        }

    def headers(self, token=None, user_id=None):
        return {
            "Authorization": f"Bearer {token or self.token}",
            "X-CyberPaw-User-ID": user_id or self.user_id,
        }

    def test_normal_conversion_passes_all_context_once(self):
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["suggestedPetState"], "encouraging")
        self.assertEqual(len(self.service.calls), 1)
        chat_request, context = self.service.calls[0]
        self.assertEqual(chat_request["user_id"], self.user_id)
        self.assertEqual(chat_request["conversation_id"], self.session_id)
        self.assertIsNone(chat_request["input_complete"])
        self.assertEqual(context["taskContext"], {"task": "Write report"})
        self.assertEqual(context["focusContext"], {"active": False})
        self.assertEqual(context["memoryContext"]["contract"], "cyberpaw.memory-context.v1")
        self.assertEqual(len(context["recentTurns"]), 1)

    def test_incomplete_input_stickers_and_sections_are_preserved(self):
        sticker = Dumpable(
            id="listen", label="Listening", alt="Listening cat", emotion="neutral",
            asset_url="/static/stickers/listening.svg",
        )
        self.service.result = SimpleNamespace(
            reply="I’m listening.",
            suggested_pet_state="listening",
            sections=[Dumpable(type="text", content="I’m listening.", delay_ms=120, sticker=None),
                      Dumpable(type="sticker", content="Listening", delay_ms=0, sticker=sticker)],
            turn=Dumpable(is_complete=False, reason="unfinished_fragment", pending_message="I want to"),
            emotion=Dumpable(primary="neutral"),
            safety=Dumpable(level="safe"),
            sticker=sticker,
            created_at="2026-07-21T03:00:00Z",
        )
        payload = self.payload()
        payload["inputComplete"] = None
        payload["stickers"] = [{"id": "wave", "label": "Wave"}]

        response = self.client.post(
            "/v1/companion/respond", headers=self.headers(), json=payload
        )

        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertFalse(body["turn"]["isComplete"])
        self.assertEqual(len(body["sections"]), 2)
        self.assertEqual(body["sticker"]["assetURL"], "/static/stickers/listening.svg")
        chat_request, _ = self.service.calls[-1]
        self.assertIsNone(chat_request["input_complete"])
        self.assertEqual(chat_request["stickers"][0]["id"], "wave")

    def test_incomplete_turn_allows_empty_service_reply(self):
        self.service.result = SimpleNamespace(
            reply="",
            suggested_pet_state="listening",
            sections=[],
            turn=Dumpable(is_complete=False, reason="unfinished_fragment", pending_message="I want to"),
            emotion=Dumpable(primary="neutral"),
            safety=Dumpable(level="safe"),
            sticker=None,
            created_at="2026-07-21T03:00:00Z",
        )

        response = self.client.post(
            "/v1/companion/respond", headers=self.headers(), json=self.payload()
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["message"], "I'm listening…")
        self.assertFalse(response.json()["turn"]["isComplete"])

    def test_stream_endpoint_emits_analysis_sections_and_done(self):
        response = self.client.post(
            "/v1/companion/respond/stream",
            headers=self.headers(),
            json=self.payload(),
        )
        self.assertEqual(response.status_code, 200)
        self.assertIn("event: analysis", response.text)
        self.assertIn("event: done", response.text)

    def test_user_id_mismatch_is_rejected_before_service_call(self):
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(user_id=str(uuid4())),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["detail"]["code"], "user_mismatch")
        self.assertEqual(self.service.calls, [])

    def test_wrong_token_is_rejected_before_service_call(self):
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(token="wrong-token"),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json()["detail"]["code"], "unauthorized")
        self.assertEqual(self.service.calls, [])

    def test_emotional_chat_timeout_has_stable_error(self):
        self.service.error = asyncio.TimeoutError()
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 504)
        self.assertEqual(response.json()["detail"]["code"], "companion_service_timeout")

    def test_malformed_emotional_chat_response_is_rejected(self):
        self.service.result = SimpleNamespace(reply="missing state")
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 502)
        self.assertEqual(
            response.json()["detail"]["code"],
            "companion_service_invalid_response",
        )

    def test_unexpected_service_error_has_stable_response(self):
        self.service.error = RuntimeError("internal prompt or provider detail")
        response = self.client.post(
            "/v1/companion/respond",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json()["detail"]["code"], "companion_service_failed")
        self.assertNotIn("internal prompt", response.text)

    def test_conversation_ids_remain_isolated(self):
        first = self.payload()
        second = self.payload()
        first["sessionID"] = str(uuid4())
        second["sessionID"] = str(uuid4())

        first_response = self.client.post(
            "/v1/companion/respond", headers=self.headers(), json=first
        )
        second_response = self.client.post(
            "/v1/companion/respond", headers=self.headers(), json=second
        )

        self.assertEqual(first_response.status_code, 200)
        self.assertEqual(second_response.status_code, 200)
        first_request, _ = self.service.calls[-2]
        second_request, _ = self.service.calls[-1]
        self.assertEqual(first_request["conversation_id"], first["sessionID"])
        self.assertEqual(second_request["conversation_id"], second["sessionID"])
        self.assertNotEqual(
            first_request["conversation_id"], second_request["conversation_id"]
        )

    def test_unbound_host_returns_service_unavailable(self):
        app = FastAPI()
        app.include_router(router)
        app.dependency_overrides[get_settings] = lambda: self.settings
        client = TestClient(app)

        response = client.post(
            "/v1/companion/respond",
            headers=self.headers(),
            json=self.payload(),
        )

        self.assertEqual(response.status_code, 503)
        self.assertEqual(
            response.json()["detail"]["code"],
            "companion_service_unavailable",
        )


if __name__ == "__main__":
    unittest.main()
