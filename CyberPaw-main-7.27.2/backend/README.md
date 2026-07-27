# CyberPaw backend

One FastAPI service exposes both persistent-memory/companion endpoints and the
Meet Your Pet generation pipeline. Provider credentials stay on the server.

## Endpoints

- `GET /health`
- `POST /v1/companion/respond`
- `POST /v1/tasks/decompose`
- `POST /v1/memory/extract`
- `POST /v1/embeddings`
- `POST /v1/pet-generations`
- `GET /v1/pet-generations/{jobId}`
- `POST /v1/pet-generations/{jobId}/refinements`
- `DELETE /v1/pet-generations/{jobId}`
- `GET /generated/...`

## Run locally

From the repository root:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r backend/requirements.txt
cp backend/.env.example .env
uvicorn backend.main:app --reload
```

Configure the iOS app with the same base URL when running the unified service:

```text
CYBERPAW_BACKEND_BASE_URL=http://127.0.0.1:8000
CYBERPAW_BACKEND_USER_ID=00000000-0000-0000-0000-000000000001
CYBERPAW_BACKEND_TOKEN=dev-change-me
PET_GENERATION_BASE_URL=http://127.0.0.1:8000
```

`PET_GENERATION_BASE_URL` is optional when it is the same as
`CYBERPAW_BACKEND_BASE_URL`; the app falls back to the latter.

## Provider configuration

Copy `.env.example` to `.env`. A single `DASHSCOPE_API_KEY` can serve both
the OpenAI-compatible chat/memory adapter and Qwen image generation, but the
base URLs are separate:

- `DASHSCOPE_BASE_URL`: OpenAI-compatible chat and embeddings endpoint.
- `QWEN_IMAGE_API_URL`: workspace-specific multimodal generation endpoint.
- `DASHSCOPE_CHAT_MODEL` and `DASHSCOPE_EMBEDDING_MODEL`: text models.
- `QWEN_IMAGE_MODEL`: visual generation model.

The image URL must use the same Alibaba Cloud region as the API key. Never put
provider credentials in Xcode, the iOS bundle, or Git.

If `DASHSCOPE_API_KEY` or `QWEN_IMAGE_API_URL` is absent, pet generation
falls back to bundled fixture animations. Companion/memory provider calls
return a configuration error when no text-provider credential is available.

## Memory API security

Requests to companion, memory extraction, and embedding endpoints must include
`X-CyberPaw-User-ID`. The ID must match the request body and, when
`CYBERPAW_ALLOWED_USER_IDS` is configured, must be in that allowlist.
If `CYBERPAW_API_TOKEN` is configured, also send:

```http
Authorization: Bearer <CYBERPAW_API_TOKEN>
```

The backend bounds context sizes, validates memory mutation evidence and target
IDs, retries one malformed extraction response with corrective feedback, and
keeps all provider secrets server-side.

## AI task decomposition

`POST /v1/tasks/decompose` uses the configured chat model to turn one goal into
two to eight ordered subtasks. The server rejects duplicate titles, past or
out-of-order suggested deadlines, and deadlines later than the user's final
deadline. One corrected model response is allowed after a contract failure.
The endpoint returns suggestions only. The iOS client lets the user edit and
select the steps before saving them to the local task repository.

## Pet generation behavior

Generation jobs are asynchronous. The proxy validates prompts, downloads model
outputs, rejects non-GIF or oversized assets, enforces the five-state manifest
(`idle`, `focused`, `encouraging`, `celebrating`, `sleepy`), and serves
validated assets from its own `/generated` path.
