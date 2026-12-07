"""Test configuration. Environment must be set before importing app modules."""
from __future__ import annotations

import os

os.environ.setdefault("NEO4J_PASSWORD", "test-neo4j-password")
os.environ.setdefault("APP_API_KEY", "test-app-key")
os.environ.setdefault("ADMIN_API_KEY", "test-admin-key")
os.environ.setdefault("ENABLE_RATE_LIMIT", "false")
os.environ.setdefault("OLLAMA_MODEL", "test-model:3b")
os.environ.setdefault("CORS_ORIGINS", "http://127.0.0.1:8080")
