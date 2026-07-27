"""Portable persistent-memory API package for CyberPaw FastAPI hosts."""

from .companion_adapter import configure_companion_service
from .errors import install_memory_error_handlers
from .router import router

__all__ = ["configure_companion_service", "install_memory_error_handlers", "router"]
