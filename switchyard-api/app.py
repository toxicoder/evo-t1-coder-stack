#!/usr/bin/env python3
"""Embedded Switchyard API shim: an OpenAI-compatible front for LiteLLM routing.

Two routes:

- ``GET /health`` reports liveness.
- ``POST /v1/chat/completions`` routes the request with the Switchyard
  ``llm_classifier`` algorithm, then forwards it to LiteLLM.

Routing: ``Router`` reads the bundled ``switchyard.toml`` (the profile
selected by ``SWITCHYARD_API_PROFILE``, default ``stage``, may override its
keys from a ``[profiles.<name>]`` table). For each request the shim derives
state/question/options from the messages, POSTs them to
``<LITELLM_BASE_URL>/decisions`` with the LiteLLM master key, reads the
per-option probabilities the classifier answers with
(``{"probabilities": {"<alias>": <float>}}``), picks the winning alias, and
forwards the original request body -- ``model`` replaced by that alias -- to
``<LITELLM_BASE_URL>/chat/completions``, returning the response body verbatim.
A failed classifier call fails open to the first candidate, the capable tier.

Environment: ``LITELLM_BASE_URL`` (default ``http://litellm:4000/v1``),
``LITELLM_MASTER_KEY``, ``SWITCHYARD_API_PROFILE`` (default ``stage``),
``SWITCHYARD_API_CONFIG`` (default the ``switchyard.toml`` beside this file),
and ``PORT`` (default ``4002``, honored when this module runs as a script;
the image's CMD passes it to uvicorn).
"""

from __future__ import annotations

import os
import tomllib
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response

DEFAULT_CLASSIFIER_PATH = "/decisions"
CONFIG_PATH = Path(
    os.environ.get(
        "SWITCHYARD_API_CONFIG",
        str(Path(__file__).resolve().with_name("switchyard.toml")),
    )
)
PROFILE = os.environ.get("SWITCHYARD_API_PROFILE", "stage")
LITELLM_BASE_URL = os.environ.get("LITELLM_BASE_URL", "http://litellm:4000/v1").rstrip("/")
LITELLM_MASTER_KEY = os.environ.get("LITELLM_MASTER_KEY", "")

DECISION_TIMEOUT = 30.0
CHAT_TIMEOUT = 300.0

app = FastAPI(title="switchyard-api")


class Router:
    """The llm_classifier router: candidates from the bundled TOML, decided over HTTP."""

    def __init__(self, config_path: Path = CONFIG_PATH, profile: str = PROFILE) -> None:
        with config_path.open("rb") as handle:
            config = tomllib.load(handle)
        overrides = config.get("profiles", {}).get(profile, {})
        if not isinstance(overrides, dict):
            raise ValueError(f"profile {profile!r} in {config_path} is not a table")
        self.routing: dict[str, Any] = {
            key: value for key, value in config.items() if key != "profiles"
        }
        self.routing.update(overrides)
        algorithm = str(self.routing.get("algorithm", "llm_classifier"))
        if algorithm != "llm_classifier":
            raise ValueError(f"this shim routes with llm_classifier only, got {algorithm!r}")

    @property
    def candidates(self) -> list[str]:
        candidates = self.routing.get("candidates")
        if not isinstance(candidates, list) or not candidates:
            raise ValueError("routing config carries no candidates")
        return [str(candidate) for candidate in candidates]

    async def route(self, body: dict[str, Any]) -> str:
        """Pick one candidate alias for the request body; fail open to the first."""
        candidates = self.candidates
        state, question = _derive_state_and_question(body)
        payload = {
            "profile": PROFILE,
            "state": state,
            "question": question,
            "options": candidates,
        }
        classifier_path = str(self.routing.get("classifier_path", DEFAULT_CLASSIFIER_PATH))
        try:
            async with httpx.AsyncClient(timeout=DECISION_TIMEOUT) as client:
                response = await client.post(
                    f"{LITELLM_BASE_URL}{classifier_path}",
                    json=payload,
                    headers=_auth_headers(),
                )
                response.raise_for_status()
                probabilities = response.json()["probabilities"]
        except (httpx.HTTPError, KeyError, ValueError):
            return candidates[0]
        if not isinstance(probabilities, dict) or not probabilities:
            return candidates[0]
        scored = {
            str(name): float(value)
            for name, value in probabilities.items()
            if str(name) in candidates and isinstance(value, (int, float))
        }
        if not scored:
            return candidates[0]
        return max(scored, key=scored.get)


_router: Router | None = None


def get_router() -> Router:
    """Build the Router from the bundled TOML once; /health never needs it."""
    global _router
    if _router is None:
        _router = Router()
    return _router


def _auth_headers() -> dict[str, str]:
    if not LITELLM_MASTER_KEY:
        return {}
    return {"Authorization": f"Bearer {LITELLM_MASTER_KEY}"}


def _message_text(content: Any) -> str:
    if content is None:
        return ""
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(
            str(block.get("text", ""))
            for block in content
            if isinstance(block, dict) and block.get("type") == "text"
        )
    return str(content)


def _derive_state_and_question(body: dict[str, Any]) -> tuple[str, str]:
    """Return (state, question): the whole conversation, then the last user turn."""
    messages = body.get("messages")
    if not isinstance(messages, list):
        raise ValueError("chat request carries no messages list")
    state_lines: list[str] = []
    question = ""
    for message in messages:
        if not isinstance(message, dict):
            continue
        role = str(message.get("role", "user"))
        text = _message_text(message.get("content"))
        state_lines.append(f"{role}: {text}")
        if role == "user":
            question = text
    return "\n".join(state_lines), question


@app.get("/health")
async def health() -> JSONResponse:
    return JSONResponse({"status": "ok"})


@app.post("/v1/chat/completions")
async def chat_completions(request: Request) -> Response:
    try:
        body = await request.json()
    except ValueError:
        return JSONResponse({"error": "request body is not valid JSON"}, status_code=400)
    if not isinstance(body, dict):
        return JSONResponse({"error": "request body is not a JSON object"}, status_code=400)
    try:
        alias = await get_router().route(body)
    except ValueError as error:
        return JSONResponse({"error": str(error)}, status_code=400)
    forward = dict(body)
    forward["model"] = alias
    try:
        async with httpx.AsyncClient(timeout=CHAT_TIMEOUT) as client:
            response = await client.post(
                f"{LITELLM_BASE_URL}/chat/completions",
                json=forward,
                headers=_auth_headers(),
            )
    except httpx.HTTPError as error:
        return JSONResponse(
            {"error": f"litellm forward failed: {type(error).__name__}"}, status_code=502
        )
    return Response(
        content=response.content,
        status_code=response.status_code,
        media_type=response.headers.get("content-type", "application/json"),
    )


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(app, host="0.0.0.0", port=int(os.environ.get("PORT", "4002")))
