"""Shared rate limiter and authentication dependencies."""
from __future__ import annotations

import secrets

from fastapi import HTTPException, Request, Security
from fastapi.security import APIKeyHeader
from slowapi import Limiter
from slowapi.util import get_remote_address

from app.config import get_settings

settings = get_settings()

limiter = Limiter(
    key_func=get_remote_address,
    default_limits=[settings.default_rate_limit],
    enabled=settings.enable_rate_limit,
)

api_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)
admin_key_header = APIKeyHeader(name="X-Admin-Key", auto_error=False)


def _unauthorized(message: str) -> HTTPException:
    return HTTPException(
        status_code=401,
        detail={"code": "unauthorized", "message": message},
        headers={"WWW-Authenticate": "ApiKey"},
    )


async def require_api_key(api_key: str | None = Security(api_key_header)) -> None:
    if not api_key or not secrets.compare_digest(api_key, settings.app_api_key):
        raise _unauthorized("A valid X-API-Key header is required")


async def require_admin_key(admin_key: str | None = Security(admin_key_header)) -> None:
    if not admin_key or not secrets.compare_digest(admin_key, settings.admin_api_key):
        raise _unauthorized("A valid X-Admin-Key header is required")
