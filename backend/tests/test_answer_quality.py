"""Regression tests for answer de-duplication and sentence-level citation validation.

Each test maps to one of the reported defects: a doubled answer, merged or
truncated evidence markers, unknown markers and factual sentences without a
citation.
"""
from __future__ import annotations

import asyncio

import pytest

from app.models.api import Citation
from app.models.evidence import (
    EdgeEvidence,
    NodeEvidence,
    PathEvidence,
    Seed,
    TraversalResult,
)
from app.services.answer_cleanup import normalize_answer
from app.services.citations import (
    EvidenceBuilder,
    EvidenceBundle,
    EvidenceItem,
    classify_sentence,
    find_citation_defects,
    repair_citation_markers,
    validate_citations,
)
from app.services.rag import RAGService, finalize_answer


def _citation(marker: str, entity_id: str, entity_type: str, source: str) -> Citation:
    return Citation(
        marker=marker,
        entity_id=entity_id,
        entity_type=entity_type,
        source=source,
        url=f"https://example.test/{entity_id}",
    )


def _bundle() -> EvidenceBundle:
    """Minimal bundle shaped like a real CVE-2021-44228 answer."""
    items = [
        EvidenceItem("E1", "[E1] NODE CVE-2021-44228", _citation("E1", "CVE-2021-44228", "CVE", "NVD")),
        EvidenceItem("E2", "[E2] NODE CWE-20", _citation("E2", "CWE-20", "CWE", "MITRE CWE")),
        EvidenceItem("E3", "[E3] NODE CWE-400", _citation("E3", "CWE-400", "CWE", "MITRE CWE")),
        EvidenceItem("E4", "[E4] NODE CAPEC-100", _citation("E4", "CAPEC-100", "CAPEC", "MITRE CAPEC")),
        EvidenceItem("E5", "[E5] NODE T1190", _citation("E5", "T1190", "Technique", "MITRE ATT&CK")),
        EvidenceItem("E6", "[E6] NODE M1051", _citation("E6", "M1051", "Mitigation", "MITRE ATT&CK")),
    ]
    return EvidenceBundle(
        items=items,
        context_text="\n".join(item.text for item in items),
        gaps=["No ATT&CK technique is mapped from CAPEC-100 in the loaded data."],
        entity_ids={item.citation.entity_id for item in items if item.citation},
    )


def _multi_type_traversal() -> TraversalResult:
    def node(identifier: str, label: str, source: str, **extra) -> NodeEvidence:
        return NodeEvidence(
            id=identifier,
            label=label,
            name=identifier,
            properties={"source": source, "source_url": f"https://example.test/{identifier}", **extra},
        )

    cve = node("CVE-2021-44228", "CVE", "NVD", cvss_score=10.0, cvss_severity="CRITICAL", kev_status=True)
    cwe20 = node("CWE-20", "CWE", "MITRE CWE", description="Improper Input Validation")
    cwe400 = node("CWE-400", "CWE", "MITRE CWE", description="Uncontrolled Resource Consumption")
    capec = node("CAPEC-100", "CAPEC", "MITRE CAPEC", description="Overflow Buffers")
    technique = node("T1190", "Technique", "MITRE ATT&CK", description="Exploit Public-Facing Application")
    mitigation = node("M1051", "Mitigation", "MITRE ATT&CK", description="Update Software")

    def edge(source: NodeEvidence, relation: str, target: NodeEvidence) -> EdgeEvidence:
        return EdgeEvidence(
            type=relation,
            source_id=source.id,
            source_label=source.label,
            target_id=target.id,
            target_label=target.label,
            source=target.properties["source"],
            confidence="official",
        )

    edges = [
        edge(cve, "HAS_WEAKNESS", cwe20),
        edge(cve, "HAS_WEAKNESS", cwe400),
        edge(cwe20, "EXPLOITED_BY", capec),
        edge(capec, "MAPS_TO", technique),
        edge(technique, "MITIGATED_BY", mitigation),
    ]
    nodes = {item.id: item for item in (cve, cwe20, cwe400, capec, technique, mitigation)}
    return TraversalResult(
        seeds=[Seed(id=cve.id, label=cve.label, score=1.0, reason="explicit ID", properties=cve.properties)],
        nodes=nodes,
        edges=edges,
        paths=[PathEvidence(nodes=[cve, cwe20, capec, technique], edges=edges[:3])],
        gaps=["No direct CAPEC mapping is loaded for CWE-400.", "No KEV entry exists for T1190."],
    )

# --- Test 1: one answer only ------------------------------------------------


def test_answer_is_not_duplicated():
    body = (
        "CVE-2021-44228 affects Apache Log4j2 through 2.15.0 [E1].\n"
        "It is exploited in the wild and listed in CISA KEV [E1].\n\n"
        "## Limits\n\nNo ATT&CK technique is mapped from CAPEC-100."
    )
    normalized = normalize_answer(body + "\n\n" + body)
    assert normalized.text == body
    assert normalized.text.count("CVE-2021-44228 affects Apache Log4j2") == 1
    assert any("duplicat" in note for note in normalized.removed)


def test_answer_prefix_and_echoed_label_are_removed():
    raw = (
        "Answer\n## Answer\nCVE-2021-44228 is critical [E1].\n\n"
        "## Answer\nCVE-2021-44228 is critical [E1]."
    )
    normalized = normalize_answer(raw)
    # The heading is real content; only the echoed label and the repeat go away.
    assert normalized.text == "## Answer\nCVE-2021-44228 is critical [E1]."
    assert "leading Answer: label" in normalized.removed


def test_unique_content_is_never_removed():
    text = (
        "## Answer\nCVE-2021-44228 is critical [E1].\n\n"
        "## Evidence chain\nCVE-2021-44228 -HAS_WEAKNESS-> CWE-20 [E2].\n\n"
        "## Limits\nNo mitigation is loaded for T1190."
    )
    normalized = normalize_answer(text)
    assert normalized.text == text
    assert normalized.removed == []


@pytest.mark.parametrize(
    "label, echo",
    [
        ("", "Answer: "),
        ("Answer: ", ""),
        ("Answer: ", "**Answer:** "),
        ("**Answer:** ", "__Answer:__ "),
    ],
)
def test_answer_is_not_duplicated_whatever_the_echoed_label(label: str, echo: str):
    body = (
        "CVE-2021-44228 is a critical flaw in Apache Log4j2 that allows remote code execution [E1].\n"
        "It is associated with CWE-20 and CWE-400 [E2] [E3]."
    )
    normalized = normalize_answer(label + body + "\n\n" + echo + body)
    assert normalized.text.count("CVE-2021-44228 is a critical flaw") == 1
    assert normalized.text.startswith("CVE-2021-44228")
    assert normalized.removed, "the duplication must be reported"


# --- Test 2 and 3: simple and multiple citations ----------------------------


def test_single_citation_is_recognised():
    check = validate_citations("CVE-2021-44228 affects Log4j2 [E1].", _bundle())
    assert check.used_markers == ["E1"]
    assert check.citations[0].entity_id == "CVE-2021-44228"
    assert check.unsupported_sentences == 0


def test_multiple_citations_are_recognised_separately():
    answer = "The vulnerability is associated with CWE-20 and CWE-400 [E2] [E3]."
    check = validate_citations(answer, _bundle())
    assert check.used_markers == ["E2", "E3"]
    assert [citation.entity_id for citation in check.citations] == ["CWE-20", "CWE-400"]
    assert check.text == answer


# --- Test 4: malformed citations -------------------------------------------


@pytest.mark.parametrize(("marker", "resolvable"), [
    ("E23E24", False),
    ("[E23E24]", False),
    ("[E23 E24]", False),
    ("[E23, E24]", False),
    ("[E4", True),
])
def test_malformed_markers_are_rejected(marker: str, resolvable: bool):
    text = f"CVE-2021-44228 affects Log4j2 {marker}."
    unknown_bundle = _bundle()
    defects = find_citation_defects(text, set(unknown_bundle.citation_map) | {"E23", "E24"})
    assert defects, f"{marker!r} should be reported as an invalid reference"
    # Only "[E4" is a truncation of an existing citation; the others cannot be
    # resolved against this bundle and must never become citations.
    check = validate_citations(text, unknown_bundle)
    assert check.used_markers == (["E4"] if resolvable else [])


def test_merged_markers_are_split_only_for_existing_evidence():
    text = "CVE-2021-44228 is critical [E1E2]. It maps to CWE-20 [E2]."
    repaired, notes = repair_citation_markers(text, set(_bundle().citation_map))
    assert repaired == "CVE-2021-44228 is critical [E1] [E2]. It maps to CWE-20 [E2]."
    assert notes

    check = validate_citations(text, _bundle())
    assert check.used_markers == ["E1", "E2"]
    assert check.text == repaired
    assert any("Repaired citation format" in warning for warning in check.warnings)


def test_unclosed_marker_at_the_end_of_a_sentence_is_closed():
    check = validate_citations("CVE-2021-44228 is critical [E1", _bundle())
    assert check.text == "CVE-2021-44228 is critical [E1]"
    assert check.used_markers == ["E1"]


def test_unresolvable_markers_are_reported_not_hidden():
    check = validate_citations("CVE-2021-44228 is critical [E1E99].", _bundle())
    assert "E99" in check.unknown_markers
    assert any("Unknown evidence markers" in warning for warning in check.warnings)


# --- Test 5: citation not in the bundle ------------------------------------


def test_unknown_citation_is_rejected():
    check = validate_citations("CVE-2021-44228 is critical [E42].", _bundle())
    assert check.used_markers == []
    assert check.citations == []
    assert check.unknown_markers == ["E42"]
    assert any("Unknown evidence markers" in warning for warning in check.warnings)


# --- Test 6: sentence without evidence -------------------------------------


def test_factual_sentence_without_citation_is_flagged():
    answer = (
        "## Answer\n"
        "CVE-2021-44228 affects Apache Log4j2 versions through 2.15.0 [E1].\n"
        "Log4Shell was probably exploited by an unknown actor to mine crypto.\n"
    )
    check = validate_citations(answer, _bundle())
    assert check.unsupported_sentences == 1
    assert check.unsupported_texts and "unknown actor" in check.unsupported_texts[0]
    assert any("sentence(s) have no evidence marker" in warning for warning in check.warnings)


def test_headings_limits_and_inferences_are_not_flagged():
    answer = (
        "## Answer\n"
        "CVE-2021-44228 is critical [E1].\n\n"
        "## Evidence chain\n"
        "CVE-2021-44228 -HAS_WEAKNESS-> CWE-20 [E2].\n\n"
        "## Inferred conclusions\n"
        "Inferred: the shared technique suggests a link that the graph does not contain.\n\n"
        "## Limits\n"
        "No ATT&CK technique is mapped from CAPEC-100 in the loaded data.\n"
        "GAP No mitigation is mapped to T1190.\n"
    )
    check = validate_citations(answer, _bundle())
    assert check.unsupported_sentences == 0
    assert not check.warnings


def test_sentence_classification():
    assert classify_sentence("## Answer").kind == "heading"
    assert classify_sentence("CVE-2021-44228 is critical [E1].").kind == "prose"
    assert classify_sentence("Log4Shell is a critical bug.").kind == "prose"
    assert classify_sentence("The loaded graph does not contain this relation.").kind == "structural"
    assert classify_sentence("Inferred: the shared technique is a hypothesis.").kind == "transition"


def test_finalize_answer_states_unverified_claims_without_inventing_evidence():
    check = validate_citations("## Answer\nA claim without any citation.\n", _bundle())
    text = finalize_answer("## Answer\nA claim without any citation.", TraversalResult(), check)
    assert "no evidence item could justify" in text
    assert "[E" not in text
    # The warning is still reported: the validator is not bypassed.
    assert any("no evidence marker" in warning for warning in check.warnings)


# --- Test 8: a single answer with several evidence types --------------------


def test_answer_with_several_evidence_types_keeps_its_references():
    bundle = EvidenceBuilder(max_chars=20000).build(_multi_type_traversal(), "Explain CVE-2021-44228")
    marker_of = {citation.entity_id: marker for marker, citation in bundle.citation_map.items()}
    expected = {"CVE-2021-44228", "CWE-20", "CWE-400", "CAPEC-100", "T1190", "M1051"}
    assert expected <= set(marker_of)

    cve = marker_of["CVE-2021-44228"]
    cwe20 = marker_of["CWE-20"]
    cwe400 = marker_of["CWE-400"]
    capec = marker_of["CAPEC-100"]
    technique = marker_of["T1190"]
    mitigation = marker_of["M1051"]
    answer = (
        "## Answer\n"
        f"CVE-2021-44228 is rated critical and listed in CISA KEV [{cve}].\n"
        f"The vulnerability is associated with CWE-20 and CWE-400 [{cwe20}] [{cwe400}].\n"
        f"CWE-20 is exploited by CAPEC-100 [{capec}].\n"
        f"CAPEC-100 maps to ATT&CK technique T1190 [{technique}].\n"
        f"T1190 is mitigated by M1051 [{mitigation}].\n\n"
        "## Limits\nNo direct CAPEC mapping is loaded for CWE-400."
    )
    check = validate_citations(answer, bundle)
    assert check.text == answer
    assert check.unsupported_sentences == 0
    assert not check.unknown_markers
    assert not check.unknown_identifiers
    # Distinct markers must stay distinct: one per cited entity, never merged.
    assert {citation.entity_id for citation in check.citations} == expected
    assert len({citation.marker for citation in check.citations}) == len(expected)
    # A path citation points at its first node, so the CVE keeps a resolvable URL.
    cve_citation = next(c for c in check.citations if c.entity_id == "CVE-2021-44228")
    assert cve_citation.entity_type in {"CVE", "Path"}
    assert cve_citation.url and cve_citation.url.endswith("CVE-2021-44228")


# --- Loose ends -----------------------------------------------------------


def test_displayed_answer_is_the_validated_answer():
    check = validate_citations("## Answer\nCVE-2021-44228 is critical [E1E2].\n", _bundle())
    displayed = finalize_answer(check.text, TraversalResult(), check)
    assert "[E1E2]" not in displayed
    assert "[E1] [E2]" in displayed


def test_rag_service_does_not_double_the_answer():
    """The RAG service returns one answer, not a concatenation of two."""

    class _StubLLM:
        # Mirrors OllamaClient.generate: the raw completion is normalised there.
        async def generate(self, question: str, evidence: str) -> str:
            raw = "Answer: CVE-2021-44228 is critical [E1].\n\nCVE-2021-44228 is critical [E1]."
            return normalize_answer(raw).text

    class _StubExpander:
        def expand(self, processed, seeds, **kwargs):
            return _multi_type_traversal()

    class _StubRetriever:
        def retrieve(self, question: str):
            class _Result:
                seeds = [Seed(id="CVE-2021-44228", label="CVE", score=1.0, reason="explicit ID", properties={})]
                warnings: list[str] = []

            return _Result()

    service = RAGService(
        retriever=_StubRetriever(),
        expander=_StubExpander(),
        graph=None,
        llm=_StubLLM(),
    )
    response = asyncio.run(service.answer("Explain CVE-2021-44228", max_depth=2))
    assert response.answer_markdown.count("CVE-2021-44228 is critical") == 1
    assert "Answer:" not in response.answer_markdown

