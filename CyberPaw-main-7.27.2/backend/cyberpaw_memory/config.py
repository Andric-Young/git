from __future__ import annotations

import os
from dataclasses import dataclass
from functools import lru_cache

from dotenv import load_dotenv


load_dotenv()


SUPPORTED_LLM_PROVIDERS = {"dashscope", "openai"}


def _int_env(name: str, default: int) -> int:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return default
    return int(raw)


def _float_env(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return default
    return float(raw)


@dataclass(frozen=True)
class Settings:
    llm_provider: str
    llm_api_key: str
    llm_base_url: str
    llm_chat_model: str
    llm_embedding_model: str
    cyberpaw_api_token: str | None
    allowed_user_ids: frozenset[str]
    request_timeout_seconds: float
    max_recent_turns: int
    max_memory_context_items: int
    max_events_per_extraction: int

    @classmethod
    def from_env(cls) -> "Settings":
        raw_allowed = os.getenv("CYBERPAW_ALLOWED_USER_IDS", "")
        allowed = frozenset(
            item.strip().lower()
            for item in raw_allowed.split(",")
            if item.strip()
        )
        provider = os.getenv("LLM_PROVIDER", "dashscope").strip().lower()
        if provider not in SUPPORTED_LLM_PROVIDERS:
            supported = ", ".join(sorted(SUPPORTED_LLM_PROVIDERS))
            raise ValueError(f"Unsupported LLM_PROVIDER '{provider}'. Expected one of: {supported}.")
        if provider == "openai":
            default_base_url = "https://api.openai.com/v1"
            api_key = os.getenv("OPENAI_API_KEY", "")
            chat_model = os.getenv("OPENAI_MODEL", "gpt-4.1-mini")
            embedding_model = os.getenv("OPENAI_EMBEDDING_MODEL", "text-embedding-3-small")
        else:
            default_base_url = "https://dashscope.aliyuncs.com/compatible-mode/v1"
            api_key = os.getenv("DASHSCOPE_API_KEY", "") or os.getenv("OPENAI_API_KEY", "")
            chat_model = os.getenv("DASHSCOPE_CHAT_MODEL", "qwen-plus")
            embedding_model = os.getenv("DASHSCOPE_EMBEDDING_MODEL", "text-embedding-v4")
        return cls(
            llm_provider=provider,
            llm_api_key=api_key,
            llm_base_url=(
                os.getenv("LLM_BASE_URL", "")
                or os.getenv("DASHSCOPE_BASE_URL", "")
                or os.getenv("OPENAI_BASE_URL", "")
                or default_base_url
            ).rstrip("/"),
            llm_chat_model=chat_model,
            llm_embedding_model=embedding_model,
            cyberpaw_api_token=os.getenv("CYBERPAW_API_TOKEN") or None,
            allowed_user_ids=allowed,
            request_timeout_seconds=_float_env("REQUEST_TIMEOUT_SECONDS", 20),
            max_recent_turns=_int_env("MAX_RECENT_TURNS", 8),
            max_memory_context_items=_int_env("MAX_MEMORY_CONTEXT_ITEMS", 8),
            max_events_per_extraction=_int_env("MAX_EVENTS_PER_EXTRACTION", 20),
        )


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    """Return process configuration while remaining overrideable in FastAPI tests."""
    return Settings.from_env()
