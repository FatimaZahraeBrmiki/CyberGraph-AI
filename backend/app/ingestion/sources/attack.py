"""MITRE ATT&CK Enterprise STIX 2.1 parser.

Only techniques, mitigations, groups and their official ``mitigates`` /
``uses`` relationships are imported. The full STIX bundle is never loaded into
Neo4j; only the defensive subset described in the tutorial.
"""
from __future__ import annotations

import json
import logging
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterator

from app.models.domain import (
    CAPEC_RE,
    TECHNIQUE_RE,
    GroupModel,
    MitigationModel,
    TechniqueModel,
    normalize_id,
)

logger = logging.getLogger(__name__)
DOWNLOAD_URL = (
    "https://raw.githubusercontent.com/mitre-attack/attack-stix-data/master/"
    "enterprise-attack/enterprise-attack.json"
)


@dataclass
class AttackBundle:
    techniques: list[TechniqueModel] = field(default_factory=list)
    mitigations: list[MitigationModel] = field(default_factory=list)
    groups: list[GroupModel] = field(default_factory=list)
    mitigates: list[dict[str, Any]] = field(default_factory=list)
    uses: list[dict[str, Any]] = field(default_factory=list)
    capec_techniques: list[dict[str, Any]] = field(default_factory=list)


def _external_reference(obj: dict[str, Any], source_name: str) -> dict[str, Any] | None:
    return next(
        (ref for ref in obj.get("external_references", []) if ref.get("source_name") == source_name),
        None,
    )


def _shorten(value: str, limit: int = 20000) -> str:
    return (value or "").strip()[:limit]


def load_attack(path: Path) -> AttackBundle:
    with path.open("r", encoding="utf-8") as handle:
        bundle = json.load(handle)
    objects = bundle.get("objects", [])
    by_stix: dict[str, dict[str, Any]] = {}

    for obj in objects:
        if obj.get("revoked") or obj.get("x_mitre_deprecated"):
            continue
        obj_type = obj.get("type")
        if obj_type not in ("attack-pattern", "course-of-action", "intrusion-set"):
            continue
        reference = _external_reference(obj, "mitre-attack")
        if not reference or not reference.get("external_id"):
            continue
        by_stix[obj["id"]] = {
            "stix_id": obj["id"],
            "type": obj_type,
            "attack_id": reference["external_id"].strip().upper(),
            "name": obj.get("name") or "",
            "description": _shorten(obj.get("description", "")),
            "url": reference.get("url")
            or f"https://attack.mitre.org/{'techniques' if obj_type == 'attack-pattern' else 'mitigations' if obj_type == 'course-of-action' else 'groups'}/{reference['external_id']}/",
        }

    result = AttackBundle()
    for obj in objects:
        if obj.get("revoked") or obj.get("x_mitre_deprecated"):
            continue
        obj_type = obj.get("type")
        if obj_type == "attack-pattern":
            info = by_stix.get(obj["id"])
            if not info:
                continue
            try:
                technique_id = normalize_id(info["attack_id"], TECHNIQUE_RE, "technique")
            except ValueError:
                continue
            capec_ids = []
            for ref in obj.get("external_references", []) or []:
                if str(ref.get("source_name", "")).lower() == "capec" and ref.get("external_id"):
                    candidate = str(ref["external_id"]).upper()
                    if not candidate.startswith("CAPEC-"):
                        candidate = f"CAPEC-{candidate}"
                    if CAPEC_RE.fullmatch(candidate):
                        capec_ids.append(candidate)
            tactics = [
                phase.get("phase_name", "")
                for phase in obj.get("kill_chain_phases", []) or []
                if phase.get("kill_chain_name") == "mitre-attack"
            ]
            result.techniques.append(
                TechniqueModel(
                    id=technique_id,
                    name=obj.get("name") or "",
                    description=_shorten(obj.get("description", "")),
                    is_subtechnique=bool(obj.get("x_mitre_is_subtechnique", False)),
                    tactics=[t for t in tactics if t],
                    platforms=list(obj.get("x_mitre_platforms", []) or []),
                    capec_ids=sorted(set(capec_ids)),
                    source_url=info["url"],
                )
            )
            for capec_id in sorted(set(capec_ids)):
                result.capec_techniques.append({"capec": capec_id, "technique": technique_id, "declared_in": "ATT&CK"})
        elif obj_type == "course-of-action":
            info = by_stix.get(obj["id"])
            if not info:
                continue
            try:
                mitigation_id = normalize_id(info["attack_id"], re.compile(r"M\d{4}"), "mitigation")
            except ValueError:
                continue
            result.mitigations.append(
                MitigationModel(
                    id=mitigation_id,
                    name=obj.get("name") or "",
                    description=_shorten(obj.get("description", "")),
                    source_url=info["url"],
                )
            )
        elif obj_type == "intrusion-set":
            info = by_stix.get(obj["id"])
            if not info:
                continue
            try:
                group_id = normalize_id(info["attack_id"], re.compile(r"G\d{4}"), "group")
            except ValueError:
                continue
            result.groups.append(
                GroupModel(
                    id=group_id,
                    name=obj.get("name") or "",
                    description=_shorten(obj.get("description", "")),
                    aliases=list(obj.get("aliases", []) or []),
                    source_url=info["url"],
                )
            )

    for obj in objects:
        if obj.get("type") != "relationship" or obj.get("revoked"):
            continue
        source = by_stix.get(obj.get("source_ref", ""))
        target = by_stix.get(obj.get("target_ref", ""))
        if not source or not target:
            continue
        relationship_type = obj.get("relationship_type")
        evidence = _shorten(obj.get("description", ""), 2000)
        if relationship_type == "mitigates" and source["type"] == "course-of-action" and target["type"] == "attack-pattern":
            result.mitigates.append(
                {
                    "mitigation": source["attack_id"],
                    "technique": target["attack_id"],
                    "evidence": evidence,
                    "source_url": source["url"],
                }
            )
        elif relationship_type == "uses" and source["type"] == "intrusion-set" and target["type"] == "attack-pattern":
            result.uses.append(
                {
                    "group": source["attack_id"],
                    "technique": target["attack_id"],
                    "evidence": evidence,
                    "source_url": source["url"],
                }
            )

    logger.info(
        "Parsed ATT&CK: techniques=%d mitigations=%d groups=%d mitigates=%d uses=%d capec_links=%d",
        len(result.techniques),
        len(result.mitigations),
        len(result.groups),
        len(result.mitigates),
        len(result.uses),
        len(result.capec_techniques),
    )
    return result


__all__ = ["AttackBundle", "DOWNLOAD_URL", "load_attack"]
