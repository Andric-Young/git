from __future__ import annotations

import json
import asyncio
from collections.abc import Awaitable, Callable
from typing import TypeVar

from fastapi import APIRouter, Depends, Header, HTTPException
from fastapi.responses import StreamingResponse
from httpx import HTTPStatusError, TimeoutException
from pydantic import ValidationError

from .companion_adapter import PetChatCompanionAdapter, get_companion_adapter
from .config import Settings, get_settings
from .extraction_retry import extract_with_one_correction
from .llm_client import OpenAICompatibleClient, get_llm_client
from .schemas import (
    CompanionRequest,
    CompanionResponse,
    EmbeddingRequest,
    EmbeddingResponse,
    MemoryExtractionRequest,
    MemoryExtractionResponse,
    TaskDecompositionRequest,
    TaskDecompositionResponse,
)
from .security import require_user
from .validation import (
    ContractValidationError,
    normalize_mutation_payloads,
    validate_companion_bounds,
    validate_event_bounds,
    validate_mutation_payloads,
    validate_task_decomposition_payloads,
)


router = APIRouter(tags=["persistent-memory"])
T = TypeVar("T")


def provide_llm_client(
    app_settings: Settings = Depends(get_settings),
) -> OpenAICompatibleClient:
    return get_llm_client(app_settings)


@router.post("/v1/companion/respond", response_model=CompanionResponse)
async def companion_respond(
    request: CompanionRequest,
    x_cyberpaw_user_id: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    app_settings: Settings = Depends(get_settings),
    companion_adapter: PetChatCompanionAdapter = Depends(get_companion_adapter),
) -> CompanionResponse:
    authenticated_user_id = require_user(
        request.userID,
        x_cyberpaw_user_id,
        authorization,
        app_settings,
    )
    validate_companion_bounds(
        recent_turn_count=len(request.recentTurns),
        memory_count=len(request.memoryContext.memories),
        max_recent_turns=app_settings.max_recent_turns,
        max_memory_context_items=app_settings.max_memory_context_items,
    )
    return await companion_adapter.respond(request, authenticated_user_id)


@router.post("/v1/companion/respond/stream")
async def companion_respond_stream(
    request: CompanionRequest,
    x_cyberpaw_user_id: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    app_settings: Settings = Depends(get_settings),
    companion_adapter: PetChatCompanionAdapter = Depends(get_companion_adapter),
) -> StreamingResponse:
    authenticated_user_id = require_user(
        request.userID, x_cyberpaw_user_id, authorization, app_settings
    )
    validate_companion_bounds(
        len(request.recentTurns),
        len(request.memoryContext.memories),
        app_settings.max_recent_turns,
        app_settings.max_memory_context_items,
    )
    response = await companion_adapter.respond(request, authenticated_user_id)

    def event(name: str, payload: dict) -> str:
        return f"event: {name}\ndata: {json.dumps(payload, ensure_ascii=False)}\n\n"

    async def events():
        yield event("analysis", {
            "turn": response.turn.model_dump(mode="json"),
            "emotion": response.emotion,
            "safety": response.safety,
            "suggestedPetState": response.suggestedPetState,
        })
        for section in response.sections:
            if section.delayMS > 0:
                await asyncio.sleep(section.delayMS / 1000)
            yield event("section", section.model_dump(mode="json"))
        yield event("done", response.model_dump(mode="json"))

    return StreamingResponse(events(), media_type="text/event-stream")


@router.post("/v1/memory/extract", response_model=MemoryExtractionResponse)
async def memory_extract(
    request: MemoryExtractionRequest,
    x_cyberpaw_user_id: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    app_settings: Settings = Depends(get_settings),
    llm_client: OpenAICompatibleClient = Depends(provide_llm_client),
) -> MemoryExtractionResponse:
    require_user(
        request.userID,
        x_cyberpaw_user_id,
        authorization,
        app_settings,
    )
    if not request.events:
        raise ContractValidationError(
            "empty_events",
            "Memory extraction requires at least one event.",
        )
    validate_event_bounds(len(request.events), app_settings.max_events_per_extraction)
    event_ids = {str(event.id) for event in request.events}
    conflicting_memory_ids = {str(memory.id) for memory in request.conflictingMemories}

    async def extract(validation_error: str | None) -> MemoryExtractionResponse:
        return await _provider_call(
            lambda: llm_client.extract_memory(request, validation_error=validation_error)
        )

    def validate(response: MemoryExtractionResponse) -> MemoryExtractionResponse:
        return _normalize_and_validate_extraction(
            response,
            event_ids=event_ids,
            conflicting_memory_ids=conflicting_memory_ids,
        )

    return await extract_with_one_correction(extract, validate)


@router.post("/v1/embeddings", response_model=EmbeddingResponse)
async def embeddings(
    request: EmbeddingRequest,
    x_cyberpaw_user_id: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    app_settings: Settings = Depends(get_settings),
    llm_client: OpenAICompatibleClient = Depends(provide_llm_client),
) -> EmbeddingResponse:
    require_user(
        request.userID,
        x_cyberpaw_user_id,
        authorization,
        app_settings,
    )
    if not request.text.strip():
        raise ContractValidationError("empty_text", "Embedding text cannot be empty.")
    return await _provider_call(lambda: llm_client.embedding(request.text))


@router.post("/v1/tasks/decompose", response_model=TaskDecompositionResponse)
async def decompose_task(
    request: TaskDecompositionRequest,
    x_cyberpaw_user_id: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
    app_settings: Settings = Depends(get_settings),
    llm_client: OpenAICompatibleClient = Depends(provide_llm_client),
) -> TaskDecompositionResponse:
    require_user(
        request.userID,
        x_cyberpaw_user_id,
        authorization,
        app_settings,
    )

    async def decompose(validation_error: str | None) -> TaskDecompositionResponse:
        return await _provider_call(
            lambda: llm_client.decompose_task(request, validation_error=validation_error)
        )

    def validate(response: TaskDecompositionResponse) -> TaskDecompositionResponse:
        validate_task_decomposition_payloads(
            [item.model_dump(mode="python") for item in response.subtasks],
            max_subtasks=request.maxSubtasks,
            current_timestamp=request.currentTimestamp,
            final_deadline=request.deadline,
        )
        return response.model_copy(update={"goal": request.goal})

    return await extract_with_one_correction(decompose, validate)


async def _provider_call(factory: Callable[[], Awaitable[T]]) -> T:
    try:
        return await factory()
    except TimeoutException as error:
        raise HTTPException(
            status_code=504,
            detail={"code": "provider_timeout", "message": "Provider request timed out."},
        ) from error
    except HTTPStatusError as error:
        status = error.response.status_code
        if status == 429:
            code = "provider_rate_limited"
        elif status >= 500:
            code = "provider_unavailable"
        else:
            code = "provider_rejected_request"
        raise HTTPException(
            status_code=502,
            detail={"code": code, "message": "Provider request failed."},
        ) from error
    except (json.JSONDecodeError, KeyError, IndexError, TypeError, ValidationError) as error:
        raise HTTPException(
            status_code=502,
            detail={
                "code": "provider_invalid_response",
                "message": "Provider returned an invalid response.",
            },
        ) from error


def _normalize_and_validate_extraction(
    response: MemoryExtractionResponse,
    event_ids: set[str],
    conflicting_memory_ids: set[str],
) -> MemoryExtractionResponse:
    payloads = [item.model_dump(mode="json") for item in response.proposedMutations]
    normalize_mutation_payloads(payloads)
    validate_mutation_payloads(
        payloads,
        event_ids=event_ids,
        conflicting_memory_ids=conflicting_memory_ids,
    )
    return MemoryExtractionResponse.model_validate({"proposedMutations": payloads})
