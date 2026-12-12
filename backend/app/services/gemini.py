"""Gemini chat client (hosted generation through Google AI Studio).

The client speaks the OpenAI-compatible surface exposed by Google
(``/v1beta/openai/chat/completions``) so the project keeps a single HTTP
dependency (``httpx``) instead of pulling in the Google SDK. It implements the
same duck-typed contract as :class:`app.services.llm.OllamaClient`:
``async generate(question, evidence) -> str`` and ``async health()``.

The free tier is rate limited (15 RPM / 1 500 RPD for gemini-2.0-flash), so the
client paces itself and retries once on a 429 instead of failing the run.
"""
from __future__ import annotations

import asyncio
import logging
import time
from typing import Any

import httpx

from app.config import get_settings
from app.services.answer_cleanup import normalize_answer
from app.services.llm import SYSTEM_PROMPT, LLMUnavailable

logger = logging.getLogger(__name__)

DEFAULT_GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta/openai"


class GeminiClient:
    """Grounded generation through the Gemini OpenAI-compatible endpoint."""

    def __init__(
        self,
        api_key: str | None = None,
        model: str | None = None,
        base_url: str | None = None,
        timeout: float | None = None,
        rpm: int = 14,
    ) -> None:
        settings = get_settings()
        self.api_key = api_key or getattr(settings, "gemini_api_key", None)
        if not self.api_key:
            raise LLMUnavailable(
                "GEMINI_API_KEY is not set; cannot use LLM_PROVIDER=gemini"
            )
        self.model = model or settings.gemini_model
        self.base_url = (base_url or settings.gemini_base_url).rstrip("/")
        self.timeout = timeout or settings.llm_timeout_seconds
        self.rpm = max(1, rpm)
        self._min_interval = 60.0 / self.rpm
        self._last_call = 0.0
        self._lock = asyncio.Lock()

    async def _pace(self) -> None:
        """Keep consecutive requests under the per-minute free-tier quota."""
        async with self._lock:
            now = time.monotonic()
            wait = self._min_interval - (now - self._last_call)
            if wait > 0:
                await asyncio.sleep(wait)
            self._last_call = time.monotonic()

    async def generate(self, question: str, evidence: str) -> str:
        """Ask Gemini for one grounded answer and return it exactly once."""
        user_message = f"QUESTION: {question}\n\nEVIDENCE:\n{evidence}"
        payload: dict[str, Any] = {
            "model": self.model,
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": user_message},
            ],
            "temperature": 0.1,
            "max_tokens": 900,
        }
        headers = {
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json",
        }
        url = f"{self.base_url}/chat/completions"

        content = ""
        for attempt in (1, 2):
            await self._pace()
            try:
                async with httpx.AsyncClient(timeout=self.timeout) as client:
                    response = await client.post(url, json=payload, headers=headers)
            except httpx.HTTPError as exc:
                raise LLMUnavailable(f"Gemini request failed: {exc}") from exc

            if response.status_code == 429 and attempt == 1:
                logger.warning("Gemini rate limited; waiting 60s before one retry")
                await asyncio.sleep(60)
                continue
            if response.status_code in (401, 403):
                raise LLMUnavailable(
                    "Gemini rejected the API key (HTTP "
                    f"{response.status_code}); check GEMINI_API_KEY"
                )
            if response.status_code == 404:
                raise LLMUnavailable(f"Gemini model '{self.model}' is not available")
            if response.status_code >= 400:
                detail = (response.text or "").strip()[:400]
                raise LLMUnavailable(
                    f"Gemini returned HTTP {response.status_code}: {detail or 'no detail'}"
                )
            data = response.json()
            choices = data.get("choices") or []
            message = (choices[0].get("message") or {}) if choices else {}
            content = (message.get("content") or "").strip()
            break

        if not content:
            raise LLMUnavailable("Gemini returned an empty answer")
        normalized = normalize_answer(content)
        if normalized.removed:
            logger.info("Normalized Gemini answer (%s)", ", ".join(normalized.removed))
        if not normalized.text:
            raise LLMUnavailable("Gemini returned an empty answer")
        return normalized.text

    async def health(self) -> tuple[bool, bool]:
        """Return (reachable, configured_model_present)."""
        headers = {"Authorization": f"Bearer {self.api_key}"}
        try:
            async with httpx.AsyncClient(base_url=self.base_url, timeout=10.0) as client:
                response = await client.get("/models", headers=headers)
                response.raise_for_status()
                models = response.json().get("data", [])
        except httpx.HTTPError:
            return False, False
        names = {model.get("id") for model in models}
        target = self.model if self.model.startswith("models/") else f"models/{self.model}"
        bare = self.model.replace("models/", "")
        return True, any(name in (target, bare) for name in names)
