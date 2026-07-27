from __future__ import annotations

from collections.abc import Awaitable, Callable
from typing import TypeVar

from .validation import ContractValidationError


T = TypeVar("T")


async def extract_with_one_correction(
    extract: Callable[[str | None], Awaitable[T]],
    validate: Callable[[T], T],
) -> T:
    """Retry one model proposal with the exact contract error as feedback."""
    response = await extract(None)
    try:
        return validate(response)
    except ContractValidationError as first_error:
        correction = f"{first_error.code}: {first_error.message}"
        return validate(await extract(correction))
