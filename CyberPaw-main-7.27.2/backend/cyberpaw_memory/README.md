# CyberPaw persistent-memory router

This package is a portable FastAPI integration for CyberPaw persistent memory.
It deliberately does not create the host application or register `/health`, so
it can coexist with the emotional-chat backend.

## Host registration

```python
from fastapi import FastAPI

from cyberpaw_memory import install_memory_error_handlers
from cyberpaw_memory.router import router as memory_router

app = FastAPI()
install_memory_error_handlers(app)
app.include_router(memory_router)
```

When the host already owns a `MemoryAwareChatService`, bind that same instance
to the compatibility endpoint:

```python
from cyberpaw_memory import configure_companion_service

configure_companion_service(app, service)
```

This is an in-process adapter. It does not call the host through HTTP and does
not invoke a second chat model.

The router currently exposes:

- `POST /v1/memory/extract`
- `POST /v1/embeddings`
- `POST /v1/companion/respond`

The companion endpoint returns `503 companion_service_unavailable` until the
host binds its existing emotional-chat service.

Configuration is read from environment variables through
`cyberpaw_memory.config.get_settings`. Provider credentials are checked only
when a provider-backed endpoint is called, so the host app can start without a
configured API key. Never place real credentials in this package or in Git.
