"""Text representation used for embeddings (documented in tutorial §8.3)."""
from __future__ import annotations

from typing import Any


def node_text(label: str, props: dict[str, Any]) -> str:
    if label == "CVE":
        return (
            f"{props.get('id', '')}. {props.get('description', '')} "
            f"Severity: {props.get('cvss_severity')}. "
            f"Known exploited: {props.get('kev_status', False)}."
        )
    if label in ("CWE", "CAPEC", "Technique", "Mitigation"):
        return f"{props.get('id', '')} {props.get('name', '')}. {str(props.get('description', ''))[:1500]}"
    if label == "Group":
        aliases = props.get("aliases") or []
        return (
            f"{props.get('id', '')} {props.get('name', '')}. "
            f"Aliases: {', '.join(aliases)}. {str(props.get('description', ''))[:800]}"
        )
    return f"{props.get('id', '')}"
