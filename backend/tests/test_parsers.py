"""Parser tests using subsets of live source downloads."""
from __future__ import annotations

import gzip
import hashlib
import json
import zipfile
from pathlib import Path

import pytest

from app.ingestion.download import read_manifest, record_download, sha256_file, write_manifest
from app.ingestion.sources import attack, capec, cwe, epss, kev, nvd, osv
from app.models.domain import CAPEC_RE, CVE_RE, CWEModel, normalize_id

FIXTURES = Path(__file__).parent / "fixtures"


def test_nvd_parse_log4shell():
    data = json.loads((FIXTURES / "nvd_log4shell.json").read_text(encoding="utf-8"))
    cve = data["vulnerabilities"][0]["cve"]
    model = nvd.parse_cve(cve)
    assert model.id == "CVE-2021-44228"
    assert model.cvss_score == 10.0
    assert model.cvss_severity == "CRITICAL"
    assert "CWE-502" in model.cwes
    assert "CWE-917" in model.cwes
    assert model.source_url == "https://nvd.nist.gov/vuln/detail/CVE-2021-44228"
    assert model.references
    assert len(model.references) <= 20


def test_nvd_missing_metrics_stay_null():
    model = nvd.parse_cve(
        {
            "id": "CVE-2025-0001",
            "descriptions": [{"lang": "en", "value": "A test CVE"}],
            "published": "2025-01-01T00:00:00.000",
            "lastModified": "2025-01-02T00:00:00.000",
            "weaknesses": [{"description": [{"lang": "en", "value": "NVD-CWE-Other"}]}],
        }
    )
    assert model.cvss_score is None
    assert model.cvss_severity is None
    assert model.cwe_placeholders == ["NVD-CWE-OTHER"]
    assert model.cwes == []


def test_cwe_parse_real_subset(tmp_path):
    xml = (FIXTURES / "cwe_sample.xml").read_bytes()
    archive = tmp_path / "cwec.xml.zip"
    with zipfile.ZipFile(archive, "w") as zf:
        zf.writestr("cwec_v5.0.xml", xml)
    models = list(cwe.parse_cwe_zip(archive))
    by_id = {model.id: model for model in models}
    assert set(by_id) == {"CWE-79", "CWE-502", "CWE-20"}
    assert by_id["CWE-502"].name == "Deserialization of Untrusted Data"
    assert "CAPEC-586" in by_id["CWE-502"].capec_ids
    assert by_id["CWE-79"].capec_ids
    assert by_id["CWE-79"].source_url.endswith("/79.html")


def test_capec_parse_real_subset():
    models = list(capec.parse_capec(FIXTURES / "capec_sample.xml"))
    by_id = {model.id: model for model in models}
    assert len(models) == 5
    assert "T1574.010" in by_id["CAPEC-1"].technique_ids
    assert by_id["CAPEC-1"].cwe_ids
    assert all(model.technique_ids for model in models)


def test_attack_parse_real_subset():
    bundle = attack.load_attack(FIXTURES / "attack_sample.json")
    techniques = {model.id: model for model in bundle.techniques}
    mitigations = {model.id: model for model in bundle.mitigations}
    groups = {model.id: model for model in bundle.groups}
    assert "T1190" in techniques
    assert "T1574.010" in techniques
    assert techniques["T1574.010"].is_subtechnique is True
    assert "M1051" in mitigations
    assert "G0016" in groups
    assert bundle.mitigates
    assert bundle.uses
    # T1148 is revoked in the live STIX bundle and must be skipped.
    assert "T1148" not in techniques


def test_kev_parse_real_subset():
    records, meta = kev.parse_kev(FIXTURES / "kev_sample.json")
    assert len(records) == 5
    assert records[0].cve_id == "CVE-2021-44228"
    assert meta["catalog_version"]
    assert any(record.known_ransomware_campaign_use for record in records)


def test_epss_parse_real_subset():
    records, score_date = epss.parse_epss(FIXTURES / "epss_sample.csv.gz")
    assert len(records) == 5
    assert score_date == "2026-12-02T12:00:21Z"
    log4shell = next(record for record in records if record.cve_id == "CVE-2021-44228")
    assert log4shell.score > 0.99
    filtered, _ = epss.parse_epss(FIXTURES / "epss_sample.csv.gz", wanted={"CVE-2021-44228"})
    assert len(filtered) == 1


def test_osv_parse_cve_and_alias_records():
    cve_data = json.loads((FIXTURES / "osv_log4shell.json").read_text(encoding="utf-8"))
    packages, edges = osv.parse_osv(cve_data, "CVE-2021-44228")
    assert packages == []
    assert edges == []

    ghsa = json.loads((FIXTURES / "osv_ghsa_log4shell.json").read_text(encoding="utf-8"))
    packages, edges = osv.parse_osv(ghsa, "CVE-2021-44228")
    assert packages
    assert any(package.ecosystem == "Maven" for package in packages)
    assert edges
    assert all(edge["cve"] == "CVE-2021-44228" for edge in edges)
    # A different CVE must not inherit this record.
    assert osv.parse_osv(ghsa, "CVE-2020-0001") == ([], [])


def test_identifier_validation():
    assert normalize_id(" cve-2021-44228 ", CVE_RE, "CVE") == "CVE-2021-44228"
    assert normalize_id("capec-586", CAPEC_RE, "CAPEC") == "CAPEC-586"
    with pytest.raises(ValueError):
        normalize_id("CVE-21-1", CVE_RE, "CVE")
    with pytest.raises(ValueError):
        CWEModel(
            id="CWE-X",
            name="bad",
            source_url="https://example.invalid",
        )


def test_manifest_is_hash_based(tmp_path):
    manifest_path = tmp_path / "manifest.json"
    write_manifest({"updated_at": None, "entries": {}}, manifest_path)
    data_file = tmp_path / "sample.json"
    data_file.write_text('{"ok": true}', encoding="utf-8")
    digest = hashlib.sha256(data_file.read_bytes()).hexdigest()
    assert sha256_file(data_file) == digest
    record_download(
        "https://example.invalid/sample.json",
        data_file,
        "test",
        digest,
        data_file.stat().st_size,
        "application/json",
        manifest_path=manifest_path,
    )
    manifest = read_manifest(manifest_path)
    entry = manifest["entries"]["https://example.invalid/sample.json"]
    assert entry["sha256"] == digest
    assert entry["bytes"] == data_file.stat().st_size
    assert entry["source"] == "test"


def test_epss_rejects_missing_header(tmp_path):
    path = tmp_path / "bad.csv.gz"
    with gzip.open(path, "wt", encoding="utf-8") as handle:
        handle.write("#model_version:x,score_date:2026-01-01\nCVE-2021-1,0.5,0.5\n")
    with pytest.raises(ValueError):
        epss.parse_epss(path)
