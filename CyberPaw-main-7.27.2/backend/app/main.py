"""Backward-compatible standalone host for the portable memory router."""

from fastapi import FastAPI

from cyberpaw_memory.errors import (
    contract_error_handler,
    install_memory_error_handlers,
    provider_config_handler,
)
from cyberpaw_memory.router import router


app = FastAPI(title="CyberPaw Memory Backend", version="0.2.0")
install_memory_error_handlers(app)
app.include_router(router)

__all__ = [
    "app",
    "contract_error_handler",
    "install_memory_error_handlers",
    "provider_config_handler",
    "router",
]
