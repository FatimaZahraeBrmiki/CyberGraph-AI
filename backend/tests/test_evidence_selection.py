"""Regression tests for evidence selection, provenance and claim checks.

These tests use in-memory ``TraversalResult`` objects: no Neo4j and no LLM.
They encode the guarantees the pipeline must keep:

* a relation the question asks for is never displaced by neighbour nodes;
* an analytic fact survives a noisy graph;
* gap lines are counted inside the context budget, not appended after it;
* the entity the question names survives a very small budget;
* an edge is cited with the dataset that asserted it;
* an omitted item is reported instead of disappearing silently;
* the validator reports an unsupported claim without invalidating the answer.
"""
from __future__ import annotations

from app.models.api import Citation
from app.models.evidence import (
    AnalyticsFact,
    EdgeEvidence,
    NodeEvidence,
    Seed,
    TraversalResult,
)
from app.services.citations import (
    EvidenceBuilder,
    EvidenceBundle,
    EvidenceItem,
    validate_citations,
)


def _cve(identifier: str, kev: bool = True) -> NodeEvidence:
    return NodeEvidence(
        identifier,
        "CVE",
        identifier,
        {
            "cvss_score": 10.0,
            "cvss_severity": "CRITICAL",
            "kev_status": kev,
            "kev_date_added": "2021-12-10",
            "epss_score": 0.97,
            "epss_percentile": "0.99",
            "epss_date": "2025-01-01",
            "description": "Remote code execution through JNDI lookup " * 8,
            "source": "NVD",
            "source_url": f"https://nvd.nist.gov/vuln/detail/{identifier}",
        },
    )


def _entity(identifier: str, label: str, name: str = '') -> NodeEvidence:
    return NodeEvidence(
        identifier,
        label,
        name or identifier,
        {
            "description": f"{label} description mentioned by the evidence lines " * 4,
            "source": f"MITRE {label}",
            "source_url": f"https://example.invalid/{identifier}",
        },
    )


def _edge(kind: str, left: str, left_label: str, right: str, right_label: str, source: str = '') -> EdgeEvidence:
    return EdgeEvidence(kind, left, left_label, right, right_label, source=source or None)


def _item(
    marker: str,
    text: str,
    *,
    kind: str = "node",
    entities: tuple[str, ...] = (),
    origin: str = "",
    source: str = "NVD",
) -> EvidenceItem:
    return EvidenceItem(
        marker=marker,
        text=f"[{marker}] {text}",
        citation=Citation(
            marker=marker,
            entity_id=entities[0] if entities else marker,
            entity_type="CVE",
            source=source,
        ),
        kind=kind,
        source=source,
        graph_origin=origin,
        entities=entities,
    )


def _bundle(items: list[EvidenceItem]) -> EvidenceBundle:
    return EvidenceBundle(
        items=items,
        context_text="\n".join(item.text for item in items),
        entity_ids={entity for item in items for entity in item.entities},
    )


def _mitigation_graph() -> TraversalResult:
    """T1190 with the eight mitigations the benchmark expects, plus noise."""
    result = TraversalResult()
    result.seeds = [Seed("T1190", "Technique", 1.0, "identifier")]
    result.nodes["T1190"] = _entity("T1190", "Technique", "Exploit Public-Facing Application")
    for index in range(8):
        mitigation = f"M10{16 + index}"
        result.nodes[mitigation] = _entity(mitigation, "Mitigation", f"Mitigation {index}")
        result.edges.append(_edge("MITIGATED_BY", "T1190", "Technique", mitigation, "Mitigation"))
    for index in range(40):
        technique = f"T{1500 + index}"
        result.nodes[technique] = _entity(technique, "Technique", f"Noise {index}")
        result.edges.append(
            _edge("MAPS_TO" if index % 2 else "EXPLOITED_BY", f"CWE-{index + 1}", "CWE", technique, "Technique")
        )
    for index in range(60):
        result.nodes[f"CWE-{900 + index}"] = _entity(f"CWE-{900 + index}", "CWE")
    return result

def test_asked_relation_is_not_displaced_by_neighbours() -> None:
    bundle = EvidenceBuilder(9000).build(
        _mitigation_graph(), "Which ATT&CK mitigations map to T1190?"
    )
    mitigations = [item for item in bundle.items if "MITIGATED_BY" in (item.graph_origin or "")]
    assert len(mitigations) == 8
    assert bundle.used_chars <= 9000
    assert bundle.items[0].citation.entity_id == "T1190"


def test_analytics_survive_a_noisy_graph() -> None:
    result = _mitigation_graph()
    result.analytics = [
        AnalyticsFact("Top CVEs by EPSS", [{"cve": "CVE-2021-44228", "epss": 0.97}])
    ]
    bundle = EvidenceBuilder(9000).build(result, "Which technique has the most mitigations?")
    assert "analytics" in [item.kind for item in bundle.items]


def test_gap_lines_are_inside_the_budget_and_never_citable() -> None:
    result = _mitigation_graph()
    result.gaps = [
        f"No CAPEC attack pattern is mapped to CWE-{index} in the loaded graph."
        for index in range(40)
    ]
    bundle = EvidenceBuilder(4000).build(result, "Which ATT&CK mitigations map to T1190?")
    assert bundle.used_chars <= 4000
    assert "GAP " in bundle.context_text
    assert all("GAP" not in item.text for item in bundle.items)


def test_named_entity_survives_a_tiny_budget() -> None:
    result = TraversalResult()
    result.seeds = [Seed("CVE-2021-44228", "CVE", 1.0, "identifier")]
    result.nodes["CVE-2021-44228"] = _cve("CVE-2021-44228")
    result.gaps = ["No CAPEC attack pattern is mapped to CWE-400 in the loaded graph."]
    bundle = EvidenceBuilder(1200).build(result, "What is CVE-2021-44228?")
    assert bundle.items
    assert bundle.items[0].citation.marker == "E1"
    assert bundle.items[0].citation.entity_id == "CVE-2021-44228"
    assert bundle.used_chars <= 1200
    assert "GAP No CAPEC" in bundle.context_text


def test_omitted_evidence_is_reported() -> None:
    result = _mitigation_graph()
    bundle = EvidenceBuilder(1500).build(result, "Which ATT&CK mitigations map to T1190?")
    assert bundle.omitted_total > 0
    assert "NOTE" in bundle.context_text
    assert all(not item.text.startswith("NOTE") for item in bundle.items)

def test_edge_citation_uses_the_dataset_that_asserted_it() -> None:
    result = TraversalResult()
    result.seeds = [Seed("CWE-79", "CWE", 1.0, "identifier")]
    result.nodes["CWE-79"] = _entity("CWE-79", "CWE")
    result.nodes["CAPEC-63"] = _entity("CAPEC-63", "CAPEC")
    result.edges.append(
        _edge("EXPLOITED_BY", "CWE-79", "CWE", "CAPEC-63", "CAPEC", source="MITRE CWE+CAPEC")
    )
    bundle = EvidenceBuilder(9000).build(result, "Which attack patterns exploit CWE-79?")
    edge_item = next(item for item in bundle.items if item.kind == "edge")
    assert edge_item.citation.source == "MITRE CWE+CAPEC"
    assert edge_item.citation.entity_id == "CAPEC-63"
    assert "(CWE-79)-[:EXPLOITED_BY]->(CAPEC-63)" == edge_item.graph_origin


def test_edge_endpoints_count_as_known_identifiers() -> None:
    result = TraversalResult()
    result.seeds = [Seed("CWE-79", "CWE", 1.0, "identifier")]
    result.nodes["CWE-79"] = _entity("CWE-79", "CWE")
    result.edges.append(_edge("EXPLOITED_BY", "CWE-79", "CWE", "CAPEC-63", "CAPEC"))
    bundle = EvidenceBuilder(9000).build(result, "Which attack patterns exploit CWE-79?")
    check = validate_citations("CWE-79 is exploited by CAPEC-63 [E2].", bundle)
    assert not any("Identifiers not present" in warning for warning in check.warnings)


def _weakness_bundle() -> EvidenceBundle:
    return _bundle(
        [
            _item("E1", "NODE CVE-2021-44228", kind="node", entities=("CVE-2021-44228",)),
            _item(
                "E2",
                "EDGE CVE-2021-44228 -HAS_WEAKNESS-> CWE-502",
                kind="edge",
                entities=("CVE-2021-44228", "CWE-502"),
                origin="(CVE-2021-44228)-[:HAS_WEAKNESS]->(CWE-502)",
            ),
        ]
    )


def test_claim_check_flags_a_contradicted_relation() -> None:
    check = validate_citations("CVE-2021-44228 uses CWE-502 [E2].", _weakness_bundle())
    assert any("uses" in finding for finding in check.claim_warnings)


def test_claim_check_accepts_the_relation_the_edge_states() -> None:
    check = validate_citations("CVE-2021-44228 has the weakness CWE-502 [E2].", _weakness_bundle())
    assert check.claim_warnings == []


def test_claim_check_flags_wrong_source_attribution() -> None:
    bundle = _bundle(
        [
            _item(
                "E1",
                "NODE CVE-2021-44228 | CVSS (NVD record): 10.0 CRITICAL",
                kind="node",
                entities=("CVE-2021-44228",),
                source="NVD",
            )
        ]
    )
    check = validate_citations("The CISA KEV catalog lists this vulnerability [E1].", bundle)
    assert any("CISA KEV" in finding for finding in check.claim_warnings)


def test_claim_check_flags_absence_used_as_proof() -> None:
    bundle = _bundle(
        [
            _item(
                "E1",
                "NODE CVE-2021-44228 | KEV (CISA KEV catalog): not listed in the loaded catalog",
                kind="node",
                entities=("CVE-2021-44228",),
            )
        ]
    )
    check = validate_citations(
        "CVE-2021-44228 is not listed in KEV, so it is not exploited [E1].", bundle
    )
    assert any("KEV entry" in finding for finding in check.claim_warnings)


def test_claim_check_flags_an_absolute_claim() -> None:
    bundle = _bundle([_item("E1", "NODE CWE-79", entities=("CWE-79",), source="MITRE CWE")])
    check = validate_citations("All CVEs with CWE-79 are listed [E1].", bundle)
    assert any("absolute" in finding for finding in check.claim_warnings)


def test_claim_warnings_never_invalidate_the_answer() -> None:
    check = validate_citations("CVE-2021-44228 uses CWE-502 [E2].", _weakness_bundle())
    assert check.claim_warnings
    assert not any("uses" in warning for warning in check.warnings)

def _benchmark_questions() -> list[dict]:
    import yaml
    from pathlib import Path

    path = Path(__file__).resolve().parent / "eval" / "benchmark.yaml"
    if not path.exists():
        return []
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    return list(data.get("questions") or [])


def test_question_profile_names_the_relation_the_benchmark_expects() -> None:
    from app.services.citations import question_profile

    questions = _benchmark_questions()
    if not questions:
        return
    for entry in questions:
        types = {edge["type"] for edge in entry.get("expected_edges") or []}
        if len(types) != 1:
            # A multi-hop question names several relations; the profile is a
            # priority hint, not a requirement, so only single-relation
            # questions must be recognised.
            continue
        profile = question_profile(entry["question"])
        assert types <= set(profile.relation_intents), entry["id"]


def test_named_entities_become_the_anchors() -> None:
    from app.services.citations import _anchors, question_profile

    questions = _benchmark_questions()
    if not questions:
        return
    for entry in questions:
        named = set(entry.get("expected_seeds") or []) & set(question_profile(entry["question"]).ids)
        if not named:
            continue
        result = TraversalResult()
        result.seeds = [Seed(identifier, "CVE", 0.1, "vector") for identifier in named]
        result.seeds.append(Seed("CWE-79", "CWE", 0.9, "vector"))
        anchors = _anchors(result, question_profile(entry["question"]))
        assert set(anchors) == named, entry["id"]
