import os
import unittest
from unittest.mock import patch
from uuid import uuid4

from fastapi import FastAPI
from fastapi.testclient import TestClient

from cyberpaw_memory import install_memory_error_handlers
from cyberpaw_memory.config import get_settings
from cyberpaw_memory.router import router


class MemoryRouterSmokeTests(unittest.TestCase):
    def setUp(self):
        get_settings.cache_clear()
        self.app = FastAPI()
        install_memory_error_handlers(self.app)
        self.app.include_router(router)
        self.client = TestClient(self.app)

    def tearDown(self):
        get_settings.cache_clear()

    def test_router_registers_memory_and_companion_endpoints_without_health(self):
        paths = {route.path for route in router.routes if hasattr(route, "path")}
        self.assertIn("/v1/memory/extract", paths)
        self.assertIn("/v1/embeddings", paths)
        self.assertIn("/v1/companion/respond", paths)
        self.assertIn("/v1/tasks/decompose", paths)
        self.assertNotIn("/health", paths)

    def test_app_imports_without_provider_key(self):
        with patch.dict(
            os.environ,
            {
                "LLM_PROVIDER": "dashscope",
                "DASHSCOPE_API_KEY": "",
                "OPENAI_API_KEY": "",
                "CYBERPAW_API_TOKEN": "",
                "CYBERPAW_ALLOWED_USER_IDS": "",
            },
            clear=False,
        ):
            get_settings.cache_clear()
            response = self.client.post(
                "/v1/embeddings",
                headers={"X-CyberPaw-User-ID": str(uuid4())},
                json={"text": "memory smoke test"},
            )

        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json()["code"], "provider_not_configured")


if __name__ == "__main__":
    unittest.main()
