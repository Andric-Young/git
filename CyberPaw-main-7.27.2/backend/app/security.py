"""Compatibility exports; use cyberpaw_memory.security in new integrations."""

from cyberpaw_memory.security import authenticate_token, require_user

__all__ = ["authenticate_token", "require_user"]
