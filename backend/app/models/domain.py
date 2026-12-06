"""Validated domain models for every ingested dataset.

Identifiers are normalized exactly once, here. Downstream code may assume the
``id`` field is canonical.
"""
from __future__ import annotations

import re

from pydantic import BaseModel, ConfigDict, Field, field_validator

CVE_RE = re.compile(r"CVE-\d{4}-\d{4,}")
CWE_RE = re.compile(r"CWE-\d+")
CAPEC_RE = re.compile(r"CAPEC-\d+")
TECHNIQUE_RE = re.compile(r"T\d{4}(?:\.\d{3})?")
MITIGATION_RE = re.compile(r"M\d{4}")
GROUP_RE = re.compile(r"G\d{4}")


def normalize_id(value: str, pattern: re.Pattern[str], label: str) -> str:
    value = value.strip().upper()
    if not pattern.fullmatch(value):
        raise ValueError(f"invalid {label} identifier: {value!r}")
    return value


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="ignore", str_strip_whitespace=True)


class CVEModel(StrictModel):
    id: str
    description: str = ""
    cvss_score: float | None = None
    cvss_severity: str | None = None
    cvss_vector: str | None = None
    published_date: str | None = None
    modified_date: str | None = None
    cwes: list[str] = Field(default_factory=list)
    cwe_placeholders: list[str] = Field(default_factory=list)
    references: list[str] = Field(default_factory=list)
    cpe_matches: list[str] = Field(default_factory=list)
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, CVE_RE, "CVE")

    @field_validator("cwes")
    @classmethod
    def _cwes(cls, values: list[str]) -> list[str]:
        result = []
        for value in values:
            value = value.strip().upper()
            if CWE_RE.fullmatch(value):
                result.append(value)
        return sorted(set(result))


class CWEModel(StrictModel):
    id: str
    name: str = ""
    description: str = ""
    abstraction: str | None = None
    status: str | None = None
    capec_ids: list[str] = Field(default_factory=list)
    related_weaknesses: list[str] = Field(default_factory=list)
    mitigations: list[str] = Field(default_factory=list)
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, CWE_RE, "CWE")

    @field_validator("capec_ids")
    @classmethod
    def _capecs(cls, values: list[str]) -> list[str]:
        return sorted({normalize_id(v, CAPEC_RE, "CAPEC") for v in values})


class CAPECModel(StrictModel):
    id: str
    name: str = ""
    description: str = ""
    prerequisites: str = ""
    likelihood: str = ""
    typical_severity: str = ""
    cwe_ids: list[str] = Field(default_factory=list)
    technique_ids: list[str] = Field(default_factory=list)
    mitigations: list[str] = Field(default_factory=list)
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, CAPEC_RE, "CAPEC")

    @field_validator("cwe_ids")
    @classmethod
    def _cwes(cls, values: list[str]) -> list[str]:
        return sorted({normalize_id(v, CWE_RE, "CWE") for v in values})

    @field_validator("technique_ids")
    @classmethod
    def _techniques(cls, values: list[str]) -> list[str]:
        return sorted({normalize_id(v, TECHNIQUE_RE, "technique") for v in values})


class TechniqueModel(StrictModel):
    id: str
    name: str = ""
    description: str = ""
    is_subtechnique: bool = False
    tactics: list[str] = Field(default_factory=list)
    platforms: list[str] = Field(default_factory=list)
    capec_ids: list[str] = Field(default_factory=list)
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, TECHNIQUE_RE, "technique")


class MitigationModel(StrictModel):
    id: str
    name: str = ""
    description: str = ""
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, MITIGATION_RE, "mitigation")


class GroupModel(StrictModel):
    id: str
    name: str = ""
    description: str = ""
    aliases: list[str] = Field(default_factory=list)
    source_url: str

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, GROUP_RE, "group")


class PackageModel(StrictModel):
    id: str
    name: str
    ecosystem: str = ""
    purl: str | None = None

    @field_validator("id")
    @classmethod
    def _id(cls, value: str) -> str:
        value = value.strip()
        if not value or len(value) > 500:
            raise ValueError("invalid package identifier")
        return value


class KEVRecord(StrictModel):
    cve_id: str
    vendor_project: str = ""
    product: str = ""
    name: str = ""
    date_added: str | None = None
    due_date: str | None = None
    required_action: str = ""
    known_ransomware_campaign_use: str = "Unknown"
    source_url: str = (
        "https://www.cisa.gov/known-exploited-vulnerabilities-catalog"
    )

    @field_validator("cve_id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, CVE_RE, "CVE")


class EPSSRecord(StrictModel):
    cve_id: str
    score: float
    percentile: float | None = None
    date: str | None = None

    @field_validator("cve_id")
    @classmethod
    def _id(cls, value: str) -> str:
        return normalize_id(value, CVE_RE, "CVE")
