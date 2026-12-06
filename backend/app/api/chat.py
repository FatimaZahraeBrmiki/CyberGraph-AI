"""Graph RAG chat endpoint."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request

from app.api.deps import limiter, require_api_key
from app.config import get_settings
from app.models.api import ChatRequest, ChatResponse
from app.services.llm import LLMUnavailable

router = APIRouter(tags=["chat"])


@router.post("/chat", response_model=ChatResponse)
@limiter.limit(get_settings().chat_rate_limit)
async def chat(request: Request, body: ChatRequest, _: None = Depends(require_api_key)) -> ChatResponse:
    rag = request.app.state.rag
    try:
        return await rag.answer(
            body.message,
            conversation_id=body.conversation_id,
            max_depth=body.options.max_depth,
            include_derived=body.options.include_derived,
        )
    except LLMUnavailable as exc:
        raise HTTPException(
            status_code=503,
            detail={"code": "llm_unavailable", "message": "The local Ollama model is unavailable. Check Settings and ollama."},
        ) from exc
