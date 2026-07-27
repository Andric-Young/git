from __future__ import annotations

from datetime import datetime
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator


class CyberPawModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class MemoryScoreComponents(CyberPawModel):
    semantic: float = 0
    lexical: float = 0
    recency: float = 0
    importance: float = 0
    verification: float = 0
    taskRelevance: float = 0


class MemoryContextEntry(CyberPawModel):
    id: UUID
    category: str
    canonicalKey: str
    assertion: str
    confidence: float
    importance: float
    userVerified: bool
    validFrom: str
    validUntil: str | None = None
    evidenceIDs: list[UUID] = Field(default_factory=list)
    matchedEvidenceIDs: list[UUID] = Field(default_factory=list)
    score: float
    scoreComponents: MemoryScoreComponents = Field(default_factory=MemoryScoreComponents)


class MemoryContextEnvelope(CyberPawModel):
    contract: str
    memories: list[MemoryContextEntry] = Field(default_factory=list)
    retrievalGeneratedAt: str
    estimatedTokenBudget: int = 0


class CompanionTurnContext(CyberPawModel):
    id: UUID
    role: str
    text: str
    createdAt: str


class CompanionRequest(CyberPawModel):
    userID: UUID | None = None
    sessionID: UUID | None = None
    userMessage: str
    recentTurns: list[CompanionTurnContext] = Field(default_factory=list)
    taskContext: dict[str, Any] = Field(default_factory=dict)
    focusContext: dict[str, Any] = Field(default_factory=dict)
    memoryContext: MemoryContextEnvelope
    currentTimestamp: str
    localeIdentifier: str
    inputComplete: bool | None = None
    persona: Literal["direct", "gentle", "empathetic"] = "empathetic"
    stickers: list["CompanionStickerInput"] = Field(default_factory=list, max_length=4)
    includeSticker: bool | None = None


class CompanionStickerInput(CyberPawModel):
    id: str
    label: str
    description: str | None = None
    imageURL: str | None = None
    context: str | None = None


class CompanionSticker(CyberPawModel):
    id: str
    label: str
    alt: str
    emotion: str
    assetURL: str


class CompanionSection(CyberPawModel):
    type: Literal["text", "sticker"]
    content: str
    delayMS: int = 0
    sticker: CompanionSticker | None = None


class CompanionTurnResult(CyberPawModel):
    isComplete: bool
    reason: str
    pendingMessage: str = ""


class CompanionResponse(CyberPawModel):
    message: str
    suggestedPetState: Literal["idle", "focused", "encouraging", "celebrating", "sleepy"] = "idle"
    sections: list[CompanionSection] = Field(default_factory=list)
    turn: CompanionTurnResult = Field(
        default_factory=lambda: CompanionTurnResult(isComplete=True, reason="complete")
    )
    emotion: dict[str, Any] = Field(default_factory=dict)
    safety: dict[str, Any] = Field(default_factory=dict)
    sticker: CompanionSticker | None = None
    createdAt: str | None = None


class MemoryEvent(CyberPawModel):
    id: UUID
    userID: UUID | None = None
    sessionID: UUID | None = None
    kind: str
    sourceType: str
    sourceObjectID: UUID
    occurredAt: str
    payload: dict[str, Any]
    sensitivity: str = "low"


class ConflictingMemory(CyberPawModel):
    id: UUID
    kind: str
    canonicalKey: str
    assertion: str
    confidence: float
    validFrom: str
    validUntil: str | None = None
    sensitivity: str
    userVerified: bool


class ProposedMemoryMutation(CyberPawModel):
    id: UUID | None = None
    operation: str
    targetMemoryID: UUID | None = None
    canonicalKey: str | None = None
    kind: str | None = None
    assertion: str | None = None
    confidence: float | None = None
    validFrom: str | None = None
    validUntil: str | None = None
    evidenceIDs: list[UUID] = Field(default_factory=list)
    supersededMemoryID: UUID | None = None
    sensitivity: str | None = None
    rationale: str | None = None

    @field_validator("operation")
    @classmethod
    def normalize_operation(cls, value: str) -> str:
        return value.upper()


class MemoryExtractionRequest(CyberPawModel):
    userID: UUID | None = None
    sessionID: UUID | None = None
    events: list[MemoryEvent] = Field(default_factory=list)
    conflictingMemories: list[ConflictingMemory] = Field(default_factory=list)
    currentTimestamp: str
    localeIdentifier: str


class MemoryExtractionResponse(CyberPawModel):
    proposedMutations: list[ProposedMemoryMutation] = Field(default_factory=list)


class EmbeddingRequest(CyberPawModel):
    userID: UUID | None = None
    text: str


class EmbeddingResponse(CyberPawModel):
    embedding: list[float]
    model: str


class TaskDecompositionRequest(CyberPawModel):
    userID: UUID | None = None
    goal: str = Field(min_length=3, max_length=1000)
    deadline: datetime
    priority: Literal["low", "medium", "high", "urgent"]
    maxSubtasks: int = Field(default=5, ge=2, le=8)
    currentTimestamp: datetime
    localeIdentifier: str = Field(default="en_US", min_length=2, max_length=40)

    @field_validator("goal")
    @classmethod
    def normalize_goal(cls, value: str) -> str:
        normalized = value.strip()
        if len(normalized) < 3:
            raise ValueError("goal must contain at least three non-whitespace characters")
        return normalized


class TaskDecompositionItem(CyberPawModel):
    title: str = Field(min_length=1, max_length=100)
    description: str = Field(default="", max_length=500)
    suggestedDeadline: datetime
    priority: Literal["low", "medium", "high", "urgent"]
    rationale: str = Field(default="", max_length=300)

    @field_validator("title", "description", "rationale")
    @classmethod
    def strip_text(cls, value: str) -> str:
        return value.strip()


class TaskDecompositionResponse(CyberPawModel):
    goal: str = Field(min_length=3, max_length=1000)
    subtasks: list[TaskDecompositionItem] = Field(min_length=2, max_length=8)


class ErrorResponse(CyberPawModel):
    code: str
    message: str
