# Real-data parser fixtures

These files are **subsets of live downloads**, not invented records.

| File | Source | Downloaded |
|---|---|---|
| `nvd_log4shell.json` | NVD API 2.0, CVE-2021-44228 | 2026-12-03 |
| `cwe_sample.xml` | CWE XML (CWE-79, CWE-502, CWE-20) | 2026-12-03 |
| `capec_sample.xml` | CAPEC XML (first five patterns with ATT&CK mappings) | 2026-12-03 |
| `attack_sample.json` | ATT&CK Enterprise STIX (T1190, T1059, T1574, T1574.010, M1051, M1048, M1030, G0016, G0007, G0034) | 2026-12-03 |
| `kev_sample.json` | CISA KEV catalog (5 entries) | 2026-12-03 |
| `epss_sample.csv.gz` | FIRST EPSS daily CSV (same 5 CVEs) | 2026-12-03 |
| `osv_log4shell.json` | OSV API, CVE-2021-44228 | 2026-12-03 |

The subsets preserve the source records (only surrounding XML/JSON containers were rebuilt).
