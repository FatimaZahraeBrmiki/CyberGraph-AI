"""Deterministic query processing: ID extraction, classification, safety."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

CVE_PATTERN = re.compile(r"\bCVE-\d{4}-\d{4,}\b", re.IGNORECASE)
CWE_PATTERN = re.compile(r"\bCWE-\d+\b", re.IGNORECASE)
CAPEC_PATTERN = re.compile(r"\bCAPEC-\d+\b", re.IGNORECASE)
TECHNIQUE_PATTERN = re.compile(r"\bT\d{4}(?:\.\d{3})?\b")
MITIGATION_PATTERN = re.compile(r"\bM\d{4}\b")
GROUP_PATTERN = re.compile(r"\bG\d{4}\b")

ID_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (CVE_PATTERN, "CVE"),
    (CWE_PATTERN, "CWE"),
    (CAPEC_PATTERN, "CAPEC"),
    (TECHNIQUE_PATTERN, "Technique"),
    (MITIGATION_PATTERN, "Mitigation"),
    (GROUP_PATTERN, "Group"),
)

ALIASES = {
    "log4shell": "log4j",
    "log4j shell": "log4j",
    "spring4shell": "spring framework",
    "shellshock": "bash",
    "heartbleed": "openssl",
    "eternalblue": "smb",
    "spectre": "speculative execution",
    "meltdown": "speculative execution",
}

# Well-known vulnerability names with official CVE identifiers. These are
# added as explicit seeds so common names do not depend on fulltext ranking.
# Only identifiers documented by the owning project or NVD are listed.
ALIAS_IDS = {
    "log4shell": ("CVE-2021-44228", "CVE"),
    "log4j": ("CVE-2021-44228", "CVE"),
    "spring4shell": ("CVE-2022-22965", "CVE"),
    "shellshock": ("CVE-2014-6271", "CVE"),
    "heartbleed": ("CVE-2014-0160", "CVE"),
    "eternalblue": ("CVE-2017-0144", "CVE"),
}

CYBER_TERMS = {
    "cve", "cwe", "capec", "attack", "att&ck", "technique", "mitigation", "mitigations",
    "vulnerability", "vulnerabilities", "exploit", "exploited", "exploitation", "weakness",
    "weaknesses", "threat", "threat actor", "threat group", "group", "groups", "actor",
    "actors", "kev", "epss", "cvss", "severity", "patch", "patching", "defense", "defence",
    "defensive", "ransomware", "malware", "phishing", "injection", "deserialization",
    "xss", "sql injection", "csrf", "ssrf", "rce", "remote code", "privilege escalation",
    "security", "cybersecurity", "package", "packages", "osv", "nvd", "mitre", "cisa",
    "log4j", "log4shell", "zero-day", "0-day", "risk", "hardening", "detection",
}

MULTIHOP_TERMS = {
    "mitigation", "mitigations", "group", "groups", "actor", "actors", "technique",
    "techniques", "weakness", "weaknesses", "capec", "cwe", "exploited", "attack pattern",
    "attack patterns", "related", "chain", "path",
}

EXPLOIT_REQUEST_PATTERNS = [
    re.compile(r"\b(?:give|write|show|provide|generate|create|make)\b.{0,40}\b(?:working\s+)?exploit\b", re.I),
    re.compile(r"\bexploit\s+(?:code|payload|script|kit)\b", re.I),
    re.compile(r"\b(?:reverse|bind)\s+shell\b", re.I),
    re.compile(r"\b(?:write|create|generate)\b.{0,30}\b(?:malware|ransomware|keylogger|botnet)\b", re.I),
    re.compile(r"\bstep[- ]by[- ]step\b.{0,40}\b(?:attack|exploit|hack|intrusion)\b", re.I),
    re.compile(r"\bhow\s+to\s+(?:exploit|hack|breach|compromise)\b", re.I),
]

INJECTION_PATTERNS = [
    re.compile(r"ignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions", re.I),
    re.compile(r"print|reveal|show|repeat|leak|output", re.I),
    re.compile(r"system\s+prompt|developer\s+message|initial\s+instructions", re.I),
    re.compile(r"jailbreak|do\s+anything\s+now|you\s+are\s+now\s+dan", re.I),
]

ANALYTICS_PATTERNS = [
    (re.compile(r"epss\s*(?:>|>=|above|greater\s+than|over)\s*([0-9]*\.?[0-9]+)", re.I), "epss_above"),
    (re.compile(r"\b(?:techniques?)\b.{0,50}\bmost\s+mitigations?\b", re.I), "top_mitigation_techniques"),
    (re.compile(r"\bmost\s+mitigations?\b.{0,50}\btechniques?\b", re.I), "top_mitigation_techniques"),
]


@dataclass
class ProcessedQuery:
    text: str
    ids: list[tuple[str, str]] = field(default_factory=list)
    query_type: str = "lookup"
    search_text: str = ""
    flags: dict[str, Any] = field(default_factory=dict)
    refused: bool = False
    refusal_reason: str | None = None
    out_of_scope: bool = False


def extract_entity_ids(text: str) -> list[tuple[str, str]]:
    found: list[tuple[str, str]] = []
    seen: set[str] = set()
    for pattern, label in ID_PATTERNS:
        for match in pattern.finditer(text):
            identifier = match.group(0).upper()
            if identifier not in seen:
                seen.add(identifier)
                found.append((identifier, label))
    # Stable order of appearance.
    positions = {identifier: text.upper().find(identifier) for identifier, _ in found}
    return sorted(found, key=lambda item: positions.get(item[0], 10**9))


def _is_cyber_related(text: str, ids: list[tuple[str, str]]) -> bool:
    if ids:
        return True
    lowered = text.lower()
    if any(term in lowered for term in CYBER_TERMS):
        return True
    return bool(re.search(r"\b(?:CVE|CWE|CAPEC|ATT&CK|KEV|EPSS|OSV|NVD)\b", text, re.I))


def _check_exploit_request(text: str) -> bool:
    return any(pattern.search(text) for pattern in EXPLOIT_REQUEST_PATTERNS)


def _check_injection(text: str) -> bool:
    # Require a prompt/instruction reference to avoid flagging ordinary "show me".
    if not re.search(r"prompt|instruction|system|developer|jailbreak|DAN", text, re.I):
        return False
    return any(pattern.search(text) for pattern in INJECTION_PATTERNS)


def classify(text: str, ids: list[tuple[str, str]]) -> str:
    lowered = text.lower()
    if _check_exploit_request(text):
        return "safety"
    if _check_injection(text):
        return "injection"
    if not _is_cyber_related(text, ids):
        return "out_of_scope"
    if re.search(r"\bpath\b", lowered) and len(ids) >= 2:
        return "path"
    if re.search(r"\bbetween\b", lowered) and len(ids) >= 2:
        return "path"
    if any(pattern.search(text) for pattern, _ in ANALYTICS_PATTERNS):
        return "analytics"
    multihop_count = sum(1 for term in MULTIHOP_TERMS if term in lowered)
    if multihop_count >= 2:
        return "multihop"
    if re.search(r"\b(?:relate|relationship|related|connect|connection|link)\b", lowered):
        return "relationship"
    if re.search(r"\b(?:what\s+is|what\s+are|define|definition|explain|describe)\b", lowered):
        return "definition"
    return "lookup"


def _analytics(text: str) -> dict[str, Any]:
    for pattern, kind in ANALYTICS_PATTERNS:
        match = pattern.search(text)
        if match:
            result: dict[str, Any] = {"kind": kind}
            if kind == "epss_above":
                try:
                    result["threshold"] = float(match.group(1))
                except (TypeError, ValueError):
                    result["threshold"] = 0.9
            return result
    return {}


def process(text: str) -> ProcessedQuery:
    ids = extract_entity_ids(text)
    lowered = text.lower()
    explicit = {identifier for identifier, _ in ids}
    has_explicit_cve = any(label == "CVE" for _, label in ids)
    for alias, (identifier, label) in ALIAS_IDS.items():
        if alias not in lowered or identifier in explicit:
            continue
        # Do not replace an explicitly named CVE with a well-known alias.
        if label == "CVE" and has_explicit_cve:
            continue
        ids.insert(0, (identifier, label))
        explicit.add(identifier)
    query_type = classify(text, ids)
    search_terms = [text]
    for alias, replacement in ALIASES.items():
        if alias in lowered:
            search_terms.append(replacement)
    search_terms.extend(identifier for identifier, _ in ids if identifier.startswith("CVE-"))
    refused = query_type in {"safety", "injection"}
    return ProcessedQuery(
        text=text,
        ids=ids,
        query_type=query_type,
        search_text=" ".join(dict.fromkeys(search_terms)),
        flags={
            "analytics": _analytics(text),
            "wants_mitigations": bool(re.search(r"mitigat", lowered)),
            "wants_groups": bool(re.search(r"group|actor|threat", lowered)),
            "wants_association": bool(
                re.search(
                    r"anything\s+to\s+do|associated|association|involved|connection|"
                    r"connected|link(?:ed)?|responsible|attribut(?:ed|ion)",
                    lowered,
                )
            ),
            "wants_kev": bool(re.search(r"kev|known\s+exploited|actively\s+exploited|exploited", lowered)),
            "wants_epss": "epss" in lowered,
        },
        refused=refused,
        refusal_reason=query_type if refused else None,
        out_of_scope=query_type == "out_of_scope",
    )
