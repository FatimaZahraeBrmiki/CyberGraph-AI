"""Dataset downloader with SHA-256 provenance manifest.

Downloads are cached under ``data/raw/<source>/`` and recorded in
``data/raw/manifest.json``. A cached file is reused when it is younger than
``max_age_hours`` (or when ``force`` is false and the hash is unchanged).
"""
from __future__ import annotations

import hashlib
import json
import logging
import os
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import httpx
from tenacity import retry, retry_if_exception_type, stop_after_attempt, wait_exponential

from app.config import get_settings

logger = logging.getLogger(__name__)
USER_AGENT = "CyberGraphAI/1.0 (educational security knowledge graph; local deployment)"


class DownloadError(RuntimeError):
    pass


def utcnow_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_manifest(manifest_path: Path | None = None) -> dict[str, Any]:
    path = manifest_path or get_settings().manifest_path
    if not path.exists():
        return {"updated_at": None, "entries": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data.get("entries"), dict):
            data["entries"] = {}
        return data
    except (json.JSONDecodeError, OSError):
        logger.warning("Manifest unreadable; starting a new one")
        return {"updated_at": None, "entries": {}}


def write_manifest(manifest: dict[str, Any], manifest_path: Path | None = None) -> None:
    path = manifest_path or get_settings().manifest_path
    path.parent.mkdir(parents=True, exist_ok=True)
    manifest["updated_at"] = utcnow_iso()
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(manifest, indent=2, sort_keys=True), encoding="utf-8")
    tmp.replace(path)


def record_download(
    url: str,
    path: Path,
    source: str,
    sha256: str,
    size: int,
    content_type: str | None = None,
    manifest_path: Path | None = None,
) -> None:
    settings = get_settings()
    manifest = read_manifest(manifest_path)
    try:
        relative = str(path.relative_to(settings.data_dir))
    except ValueError:
        relative = str(path)
    manifest["entries"][url] = {
        "source": source,
        "path": relative,
        "sha256": sha256,
        "bytes": size,
        "content_type": content_type,
        "downloaded_at": utcnow_iso(),
    }
    write_manifest(manifest, manifest_path)
    logger.info("Downloaded %s (%d bytes, sha256=%s…)", source, size, sha256[:12])


@retry(
    stop=stop_after_attempt(4),
    wait=wait_exponential(min=2, max=20),
    retry=retry_if_exception_type((httpx.HTTPError, OSError, DownloadError)),
    reraise=True,
)
def _httpx_download(url: str, destination: Path, headers: dict[str, str]) -> tuple[str, int, str | None]:
    settings = get_settings()
    digest = hashlib.sha256()
    size = 0
    content_type: str | None = None
    with httpx.Client(
        follow_redirects=True,
        timeout=httpx.Timeout(settings.http_timeout_seconds, connect=30.0),
        headers={"User-Agent": USER_AGENT, **headers},
    ) as client:
        with client.stream("GET", url) as response:
            response.raise_for_status()
            content_type = response.headers.get("content-type")
            tmp = destination.with_suffix(destination.suffix + ".part")
            with tmp.open("wb") as handle:
                for chunk in response.iter_bytes(1024 * 256):
                    if not chunk:
                        continue
                    handle.write(chunk)
                    digest.update(chunk)
                    size += len(chunk)
            if size == 0:
                tmp.unlink(missing_ok=True)
                raise DownloadError(f"empty response from {url}")
            tmp.replace(destination)
    return digest.hexdigest(), size, content_type


def _urllib_download(url: str, destination: Path, headers: dict[str, str]) -> tuple[str, int, str | None]:
    """Fallback for environments whose TLS stack rejects a source."""
    digest = hashlib.sha256()
    size = 0
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, **headers})
    tmp = destination.with_suffix(destination.suffix + ".part")
    with urllib.request.urlopen(request, timeout=get_settings().http_timeout_seconds) as response:  # noqa: S310
        content_type = response.headers.get("content-type")
        with tmp.open("wb") as handle:
            while True:
                chunk = response.read(1024 * 256)
                if not chunk:
                    break
                handle.write(chunk)
                digest.update(chunk)
                size += len(chunk)
    if size == 0:
        tmp.unlink(missing_ok=True)
        raise DownloadError(f"empty response from {url}")
    tmp.replace(destination)
    return digest.hexdigest(), size, content_type


def download(
    url: str,
    filename: str,
    source: str,
    *,
    force: bool = False,
    max_age_hours: float = 24.0,
    headers: dict[str, str] | None = None,
) -> Path:
    settings = get_settings()
    directory = settings.raw_dir / source
    directory.mkdir(parents=True, exist_ok=True)
    destination = directory / filename
    manifest = read_manifest()
    entry = manifest["entries"].get(url)

    if destination.exists() and entry and not force:
        age_hours = (time.time() - destination.stat().st_mtime) / 3600
        if age_hours < max_age_hours:
            logger.info("Using cached %s (%.1f h old)", destination.name, age_hours)
            return destination
        if sha256_file(destination) == entry.get("sha256"):
            logger.info("Using cached %s (hash unchanged)", destination.name)
            return destination

    destination.parent.mkdir(parents=True, exist_ok=True)
    headers = headers or {}
    try:
        digest, size, content_type = _httpx_download(url, destination, headers)
    except Exception as exc:  # noqa: BLE001 - retry/fallback below
        logger.warning("httpx download failed for %s (%s); trying urllib", url, exc)
        digest, size, content_type = _urllib_download(url, destination, headers)
    record_download(url, destination, source, digest, size, content_type)
    return destination


def download_to_path(
    url: str,
    destination: Path,
    *,
    headers: dict[str, str] | None = None,
    force: bool = False,
) -> Path:
    """Download to an explicit path (used by tests/large datasets)."""
    if destination.exists() and not force:
        return destination
    destination.parent.mkdir(parents=True, exist_ok=True)
    headers = headers or {}
    try:
        digest, size, content_type = _httpx_download(url, destination, headers)
    except Exception as exc:  # noqa: BLE001
        logger.warning("httpx download failed (%s); trying urllib", exc)
        digest, size, content_type = _urllib_download(url, destination, headers)
    record_download(url, destination, destination.parent.name, digest, size, content_type)
    return destination


def manifest_summary() -> list[dict[str, Any]]:
    manifest = read_manifest()
    rows = []
    for url, entry in manifest["entries"].items():
        rows.append({"url": url, **entry})
    return sorted(rows, key=lambda row: row.get("downloaded_at") or "", reverse=True)


def safe_filename(name: str) -> str:
    return os.path.basename(name.replace("\\", "/")) or "download.bin"


def now_stamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
