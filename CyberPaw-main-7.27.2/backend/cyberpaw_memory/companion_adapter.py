from __future__ import annotations

import asyncio
import logging
from collections.abc import Callable
from typing import Any, Protocol

from fastapi import FastAPI, HTTPException

from .schemas import CompanionRequest, CompanionResponse


logger = logging.getLogger(__name__)


class EmotionalChatService(Protocol):
    async def process(
        self,
        request: Any,
        extra_context: dict[str, Any] | None = None,
    ) -> Any: ...


ChatRequestFactory = Callable[..., Any]


class PetChatCompanionAdapter:
    """Translate the iOS `/v1` contract into pet-llm's internal chat service."""

    def __init__(
        self,
        service: EmotionalChatService,
        chat_request_factory: ChatRequestFactory | None = None,
    ) -> None:
        self.service = service
        self.chat_request_factory = chat_request_factory or _pet_chat_request_factory

    async def respond(
        self,
        request: CompanionRequest,
        authenticated_user_id: str,
    ) -> CompanionResponse:
        context = _generation_context(request)
        try:
            chat_request = self.chat_request_factory(
                user_id=authenticated_user_id,
                conversation_id=str(request.sessionID or "default"),
                message=request.userMessage,
                persona=request.persona,
                input_complete=request.inputComplete,
                stickers=[_sticker_input(item) for item in request.stickers],
                include_sticker=request.includeSticker,
                metadata=context,
            )
            result = await self.service.process(chat_request, extra_context=context)
        except HTTPException:
            raise
        except (asyncio.TimeoutError, TimeoutError) as error:
            raise HTTPException(
                status_code=504,
                detail={
                    "code": "companion_service_timeout",
                    "message": "Emotional chat service timed out.",
                },
            ) from error
        except Exception as error:
            raise HTTPException(
                status_code=502,
                detail={
                    "code": "companion_service_failed",
                    "message": "Emotional chat service failed to generate a response.",
                },
            ) from error

        try:
            message = result.reply
            raw_state = getattr(result.suggested_pet_state, "value", result.suggested_pet_state)
            turn = getattr(result, "turn", None)
            is_complete = getattr(turn, "is_complete", True)
            if not isinstance(message, str):
                raise ValueError("reply is not text")
            if not message.strip():
                if is_complete:
                    raise ValueError("completed reply is empty")
                message = "I'm listening…"
            state = _ios_pet_state(str(raw_state))
            sections = [_section(item) for item in getattr(result, "sections", [])]
            emotion = getattr(result, "emotion", None)
            safety = getattr(result, "safety", None)
            sticker = getattr(result, "sticker", None)
            return CompanionResponse(
                message=message,
                suggestedPetState=state,
                sections=sections,
                turn={
                    "isComplete": is_complete,
                    "reason": getattr(turn, "reason", "complete"),
                    "pendingMessage": getattr(turn, "pending_message", ""),
                },
                emotion=emotion.model_dump(mode="json") if emotion else {},
                safety=safety.model_dump(mode="json") if safety else {},
                sticker=_sticker(sticker) if sticker else None,
                createdAt=getattr(result, "created_at", None),
            )
        except (AttributeError, TypeError, ValueError) as error:
            logger.exception("Invalid emotional-chat response during /v1 adaptation")
            raise HTTPException(
                status_code=502,
                detail={
                    "code": "companion_service_invalid_response",
                    "message": "Emotional chat service returned an invalid response.",
                },
            ) from error


def get_companion_adapter() -> PetChatCompanionAdapter:
    """Host dependency that must be bound to its existing emotional-chat service."""
    raise HTTPException(
        status_code=503,
        detail={
            "code": "companion_service_unavailable",
            "message": "Emotional chat service is not configured in this host.",
        },
    )


def configure_companion_service(
    app: FastAPI,
    service: EmotionalChatService,
    chat_request_factory: ChatRequestFactory | None = None,
) -> PetChatCompanionAdapter:
    """Bind an existing pet-llm service without importing the host app or using HTTP."""
    adapter = PetChatCompanionAdapter(service, chat_request_factory)
    app.dependency_overrides[get_companion_adapter] = lambda: adapter
    return adapter


def _pet_chat_request_factory(**values: Any) -> Any:
    try:
        from pet_chat.models import ChatRequest
    except ImportError as error:
        raise HTTPException(
            status_code=503,
            detail={
                "code": "companion_service_unavailable",
                "message": "The pet_chat package is not installed in this host.",
            },
        ) from error
    return ChatRequest(**values)


def _generation_context(request: CompanionRequest) -> dict[str, Any]:
    return {
        "taskContext": request.taskContext,
        "focusContext": request.focusContext,
        "memoryContext": request.memoryContext.model_dump(mode="json"),
        "recentTurns": [turn.model_dump(mode="json") for turn in request.recentTurns],
        "currentTimestamp": request.currentTimestamp,
        "localeIdentifier": request.localeIdentifier,
    }


def _sticker_input(item: Any) -> dict[str, Any]:
    return {
        "id": item.id,
        "label": item.label,
        "description": item.description,
        "image_url": item.imageURL,
        "context": item.context,
    }


def _sticker(item: Any) -> dict[str, Any]:
    return {
        "id": item.id,
        "label": item.label,
        "alt": item.alt,
        "emotion": getattr(item.emotion, "value", item.emotion),
        "assetURL": item.asset_url,
    }


def _section(item: Any) -> dict[str, Any]:
    return {
        "type": getattr(item.type, "value", item.type),
        "content": item.content,
        "delayMS": item.delay_ms,
        "sticker": _sticker(item.sticker) if item.sticker else None,
    }


def _ios_pet_state(value: str) -> str:
    mapping = {
        "idle": "idle",
        "focused": "focused",
        "encouraging": "encouraging",
        "celebrating": "celebrating",
        "sleepy": "sleepy",
        "listening": "idle",
        "comforting": "encouraging",
        "alert": "encouraging",
    }
    if value not in mapping:
        raise ValueError(f"unsupported pet state: {value}")
    return mapping[value]
