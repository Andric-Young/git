"""Compatibility exports; use cyberpaw_memory.llm_client in new integrations."""

from cyberpaw_memory.llm_client import (
    OpenAICompatibleClient,
    ProviderConfigurationError,
    get_llm_client,
)

__all__ = [
    "OpenAICompatibleClient",
    "ProviderConfigurationError",
    "get_llm_client",
]
