"""CyberPaw pet-generation proxy."""

from __future__ import annotations

import asyncio
import json
import os
import shutil
import time
import uuid
import urllib.request
from pathlib import Path
from typing import Any

from fastapi import BackgroundTasks, FastAPI, HTTPException, Request, Response
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

try:
    from .cyberpaw_memory import install_memory_error_handlers
    from .cyberpaw_memory.router import router as memory_router
except ImportError:  # Support `uvicorn main:app` from inside backend/.
    from cyberpaw_memory import install_memory_error_handlers
    from cyberpaw_memory.router import router as memory_router


ROOT = Path(__file__).resolve().parents[1]
GENERATED_ROOT = Path(__file__).resolve().parent / "generated"
GENERATED_ROOT.mkdir(parents=True, exist_ok=True)

app = FastAPI(title="CyberPaw Pet Generation API", version="1.0")
app.mount("/generated", StaticFiles(directory=GENERATED_ROOT), name="generated")


class GenerationRequest(BaseModel):
    profileID: str
    name: str = Field(min_length=1, max_length=80)
    species: str
    visualDescription: str = Field(min_length=1, max_length=500)
    petDNA: dict[str, float]
    previousVersion: str | None = None
    refinementPrompt: str | None = Field(default=None, max_length=500)


JOBS: dict[str, dict[str, Any]] = {}
REQUEST_TIMES: dict[str, list[float]] = {}


class FixtureGenerationProvider:
    """Deterministic provider used until a model-specific adapter is configured."""

    prefixes = {
        "cat": "CyberPawCat/cyberpaw-cat",
        "dog": "Clawd/clawd",
        "rabbit": "Cloudpuff/cloudpuff",
        "bird": "Cloudpuff/cloudpuff",
        "fantasy": "UltimateEarthTitan/ultimate-earth-titan",
        "letAIDecide": "Nailong/nailong512",
    }
    suffixes = {
        "idle": "idle",
        "focused": "review",
        "encouraging": "waving",
        "celebrating": "jumping",
        "sleepy": "waiting",
    }

    async def generate(self, job_id: str, payload: GenerationRequest, base_url: str) -> None:
        job = JOBS[job_id]
        for status, progress in (("generating", 0.28), ("animating", 0.58), ("validating", 0.86)):
            await asyncio.sleep(0.55)
            if job.get("cancelled"):
                return
            job.update(status=status, progress=progress)

        version = f"v-{int(time.time())}-{uuid.uuid4().hex[:6]}"
        output_dir = GENERATED_ROOT / payload.profileID / version
        output_dir.mkdir(parents=True, exist_ok=True)
        prefix = self.prefixes.get(payload.species, self.prefixes["letAIDecide"])
        assets: dict[str, dict[str, str | None]] = {}

        for mood, suffix in self.suffixes.items():
            source = ROOT / "CyberPaw" / "Assets" / "Pets" / f"{prefix}-{suffix}.gif"
            if not source.exists():
                raise FileNotFoundError(source)
            destination = output_dir / f"{mood}.gif"
            shutil.copy2(source, destination)
            assets[mood] = {
                "url": f"{base_url}generated/{payload.profileID}/{version}/{mood}.gif",
                "checksum": None,
            }

        prompt = payload.visualDescription
        if payload.refinementPrompt:
            prompt += f" Refinement: {payload.refinementPrompt}"
        job.update(
            status="ready",
            progress=1.0,
            manifest={
                "version": version,
                "assets": assets,
                "sourcePrompt": prompt,
                "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            },
        )


class WebhookGenerationProvider:
    """Adapter for a real model pipeline hosted behind one team-owned webhook.

    The webhook receives the normalized generation request and must return an
    `assets` object containing HTTPS URLs for the five required moods.
    """

    def __init__(self, url: str, token: str | None) -> None:
        self.url = url
        self.token = token

    async def generate(self, job_id: str, payload: GenerationRequest, base_url: str) -> None:
        job = JOBS[job_id]
        job.update(status="generating", progress=0.25)
        response = await asyncio.to_thread(self._request_assets, payload)
        job.update(status="animating", progress=0.58)

        remote_assets = response.get("assets", {})
        required = {"idle", "focused", "encouraging", "celebrating", "sleepy"}
        if set(remote_assets) != required:
            raise ValueError("provider response must contain exactly five mood assets")

        version = str(response.get("version") or f"v-{int(time.time())}-{uuid.uuid4().hex[:6]}")
        output_dir = GENERATED_ROOT / payload.profileID / version
        output_dir.mkdir(parents=True, exist_ok=True)
        job.update(status="validating", progress=0.84)
        assets: dict[str, dict[str, str | None]] = {}
        for mood in sorted(required):
            destination = output_dir / f"{mood}.gif"
            await asyncio.to_thread(self._download_gif, str(remote_assets[mood]), destination)
            assets[mood] = {
                "url": f"{base_url}generated/{payload.profileID}/{version}/{mood}.gif",
                "checksum": None,
            }

        prompt = payload.visualDescription
        if payload.refinementPrompt:
            prompt += f" Refinement: {payload.refinementPrompt}"
        job.update(
            status="ready",
            progress=1.0,
            manifest={
                "version": version,
                "assets": assets,
                "sourcePrompt": prompt,
                "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            },
        )

    def _request_assets(self, payload: GenerationRequest) -> dict[str, Any]:
        body = payload.model_dump_json(by_alias=True).encode()
        request = urllib.request.Request(self.url, data=body, method="POST")
        request.add_header("Content-Type", "application/json")
        if self.token:
            request.add_header("Authorization", f"Bearer {self.token}")
        with urllib.request.urlopen(request, timeout=150) as response:
            return json.loads(response.read())

    @staticmethod
    def _download_gif(url: str, destination: Path) -> None:
        request = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(request, timeout=30) as response:
            data = response.read(20_000_001)
        if len(data) > 20_000_000:
            raise ValueError("provider asset exceeds 20 MB")
        if not (data.startswith(b"GIF87a") or data.startswith(b"GIF89a")):
            raise ValueError("provider returned a non-GIF asset")
        destination.write_bytes(data)


provider_webhook = os.getenv("PET_GENERATOR_WEBHOOK_URL")
if os.getenv("DASHSCOPE_API_KEY"):
    try:
        from .qwen_provider import QwenGenerationProvider
    except ImportError:  # Support `uvicorn main:app` from inside backend/.
        from qwen_provider import QwenGenerationProvider

    provider = QwenGenerationProvider(GENERATED_ROOT)
elif provider_webhook:
    provider = WebhookGenerationProvider(provider_webhook, os.getenv("PET_GENERATOR_TOKEN"))
else:
    provider = FixtureGenerationProvider()


def validate_content(payload: GenerationRequest) -> None:
    blocked_terms = {"explicit sexual", "graphic violence", "hate symbol"}
    normalized = f"{payload.visualDescription} {payload.refinementPrompt or ''}".lower()
    if any(term in normalized for term in blocked_terms):
        raise HTTPException(status_code=422, detail="The prompt contains unsupported content.")


async def run_generation(job_id: str, payload: GenerationRequest, base_url: str) -> None:
    try:
        timeout = float(os.getenv("PET_GENERATION_JOB_TIMEOUT_SECONDS", "900"))
        await asyncio.wait_for(provider.generate(job_id, payload, base_url), timeout=timeout)
    except Exception as error:  # job boundary: return a recoverable client error
        JOBS[job_id].update(
            status="failed",
            recoverableError=f"Generation failed: {error}",
        )


def create_job(payload: GenerationRequest, request: Request, tasks: BackgroundTasks) -> dict[str, Any]:
    validate_content(payload)
    now = time.time()
    recent = [timestamp for timestamp in REQUEST_TIMES.get(payload.profileID, []) if now - timestamp < 3600]
    if len(recent) >= 10:
        raise HTTPException(status_code=429, detail="Generation limit reached. Try again later.")
    recent.append(now)
    REQUEST_TIMES[payload.profileID] = recent
    job_id = uuid.uuid4().hex
    JOBS[job_id] = {
        "id": job_id,
        "status": "queued",
        "progress": 0.05,
        "recoverableError": None,
        "manifest": None,
    }
    base_url = str(request.base_url)
    tasks.add_task(run_generation, job_id, payload, base_url)
    return JOBS[job_id]


@app.post("/v1/pet-generations", status_code=202)
def start_generation(payload: GenerationRequest, request: Request, tasks: BackgroundTasks) -> dict[str, Any]:
    return create_job(payload, request, tasks)


@app.post("/v1/pet-generations/{generation_id}/refinements", status_code=202)
def start_refinement(
    generation_id: str,
    payload: GenerationRequest,
    request: Request,
    tasks: BackgroundTasks,
) -> dict[str, Any]:
    if not payload.previousVersion:
        raise HTTPException(status_code=422, detail="previousVersion is required")
    return create_job(payload, request, tasks)


@app.get("/v1/pet-generations/{job_id}")
def generation_status(job_id: str) -> dict[str, Any]:
    if job_id not in JOBS:
        raise HTTPException(status_code=404, detail="Unknown generation job")
    return JOBS[job_id]


@app.delete("/v1/pet-generations/{job_id}", status_code=204, response_class=Response)
def cancel_generation(job_id: str) -> Response:
    if job_id in JOBS:
        JOBS[job_id]["cancelled"] = True
    return Response(status_code=204)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "provider": provider.__class__.__name__}


install_memory_error_handlers(app)
app.include_router(memory_router)
