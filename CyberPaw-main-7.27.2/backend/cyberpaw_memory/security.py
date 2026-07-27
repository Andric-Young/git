from __future__ import annotations

import secrets

from fastapi import HTTPException

from .config import Settings
from .validation import ContractValidationError, validate_user_isolation


def authenticate_token(
    authorization: str | None,
    configured_token: str | None,
) -> None:
    if not configured_token:
        return
    expected = f"Bearer {configured_token}"
    if authorization is None or not secrets.compare_digest(authorization, expected):
        raise HTTPException(
            status_code=401,
            detail={"code": "unauthorized", "message": "Invalid backend token."},
        )


def require_user(
    body_user_id: object | None,
    x_cyberpaw_user_id: str | None,
    authorization: str | None,
    app_settings: Settings,
) -> str:
    authenticate_token(authorization, app_settings.cyberpaw_api_token)
    try:
        return validate_user_isolation(
            header_user_id=x_cyberpaw_user_id,
            body_user_id=body_user_id,
            allowed_user_ids=app_settings.allowed_user_ids,
        )
    except ContractValidationError as error:
        raise HTTPException(
            status_code=403,
            detail={"code": error.code, "message": error.message},
        ) from error
