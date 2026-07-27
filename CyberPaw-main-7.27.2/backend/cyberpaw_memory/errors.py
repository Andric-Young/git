from __future__ import annotations

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

from .llm_client import ProviderConfigurationError
from .schemas import ErrorResponse
from .validation import ContractValidationError


async def contract_error_handler(
    _: Request,
    error: ContractValidationError,
) -> JSONResponse:
    return JSONResponse(
        status_code=422,
        content=ErrorResponse(code=error.code, message=error.message).model_dump(),
    )


async def provider_config_handler(
    _: Request,
    error: ProviderConfigurationError,
) -> JSONResponse:
    return JSONResponse(
        status_code=503,
        content=ErrorResponse(code="provider_not_configured", message=str(error)).model_dump(),
    )


def install_memory_error_handlers(app: FastAPI) -> None:
    """Install app-level handlers that cannot travel with an APIRouter."""
    app.add_exception_handler(ContractValidationError, contract_error_handler)
    app.add_exception_handler(ProviderConfigurationError, provider_config_handler)
