"""Application configuration.

Secrets are intentionally required (no defaults): a missing ``.env`` makes the
application fail fast instead of silently starting with a weak credential.
"""
from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from typing import Literal

from pydantic import Field, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

BACKEND_DIR = Path(__file__).resolve().parent.parent
PROJECT_DIR = BACKEND_DIR.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=(PROJECT_DIR / ".env", BACKEND_DIR / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
        case_sensitive=False,
    )

    app_name: str = "CyberGraph AI"
    version: str = "1.0.0"
    log_level: str = "INFO"

    # --- Neo4j ---------------------------------------------------------
    neo4j_uri: str = "bolt://localhost:7687"
    neo4j_user: str = "neo4j"
    neo4j_password: str
    neo4j_database: str = "neo4j"

    # --- LLM provider ---------------------------------------------------
    # ``ollama`` keeps generation fully local; ``gemini`` uses Google AI Studio.
    llm_provider: Literal["ollama", "gemini"] = "ollama"
    ollama_url: str = "http://localhost:11434"
    ollama_model: str = "llama3.2:3b"
    llm_timeout_seconds: float = 180.0
    gemini_api_key: str | None = None
    gemini_model: str = "gemini-2.0-flash"
    gemini_base_url: str = "https://generativelanguage.googleapis.com/v1beta/openai"

    # --- Embeddings ----------------------------------------------------
    embedding_model: str = "BAAI/bge-small-en-v1.5"
    embedding_device: str = "cpu"
    embedding_dimensions: int = 384
    embedding_batch_size: int = 64
    query_prefix: str = "Represent this sentence for searching relevant passages: "

    # --- Security ------------------------------------------------------
    app_api_key: str
    admin_api_key: str
    nvd_api_key: str | None = None
    enable_rate_limit: bool = True
    chat_rate_limit: str = "10/minute"
    default_rate_limit: str = "60/minute"
    max_request_body_bytes: int = 8192
    cors_origins: str = ""  # comma separated; empty = no cross-origin browser access

    # --- Retrieval / Graph RAG ----------------------------------------
    vector_k_per_index: int = 8
    vector_threshold: float = 0.55
    max_seeds: int = 12
    max_depth: int = 4
    max_nodes: int = 150
    max_context_chars: int = 12000
    max_paths: int = 25

    # --- Ingestion -----------------------------------------------------
    data_dir: Path = BACKEND_DIR / "data"
    http_timeout_seconds: float = 90.0
    nvd_requests_per_page: int = 2000
    nvd_page_delay_with_key: float = 0.7
    nvd_page_delay_without_key: float = 6.5
    nvd_kev_limit: int = 0  # 0 = all KEV CVEs (slow without an NVD API key)
    osv_limit: int = 250
    initial_cve_keyword: str = "log4j"

    @field_validator("neo4j_password", "app_api_key", "admin_api_key")
    @classmethod
    def _non_empty_secret(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("secret must not be empty")
        return value

    @model_validator(mode="after")
    def _check_provider_secrets(self) -> "Settings":
        if self.llm_provider == "gemini" and not (self.gemini_api_key or "").strip():
            raise ValueError(
                "gemini_api_key (GEMINI_API_KEY) is required when llm_provider=gemini"
            )
        return self

    @property
    def cors_origin_list(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]

    @property
    def raw_dir(self) -> Path:
        return self.data_dir / "raw"

    @property
    def processed_dir(self) -> Path:
        return self.data_dir / "processed"

    @property
    def manifest_path(self) -> Path:
        return self.raw_dir / "manifest.json"


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    settings = Settings()
    settings.raw_dir.mkdir(parents=True, exist_ok=True)
    settings.processed_dir.mkdir(parents=True, exist_ok=True)
    return settings
