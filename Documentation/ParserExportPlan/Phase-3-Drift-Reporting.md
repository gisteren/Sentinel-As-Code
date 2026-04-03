# Phase 3 - Drift Reporting

Estimated effort: 0.5-1 day

## Status

- Completed on 2026-04-03.
- Implemented as standalone script: `Scripts/Compare-ParserDrift.ps1`.
- Validated with repeated runs and reproducible report outputs.

## Deliverables

- Machine-readable report:
	- `artifacts/parser-export/parser-drift-report.json`
- Human-readable report:
	- `artifacts/parser-export/parser-drift-report.md`

## Implemented Logic

- Compare staged parser YAML vs repo parser YAML by `functionAlias`.
- Compare canonical SHA-256 hashes for content equality.
- Classify each alias as:
	- `missingInRepo`
	- `missingInWorkspace`
	- `changed`
	- `unchanged`
- Support configurable report path formatting:
	- `-PathMode Absolute|Relative`
	- `-RelativePathBase`

## Tasks

1. Compare staged exports vs repo parsers by functionAlias and canonical hash.
- Owner: Detection Engineer
- Effort: 2-3 hours

2. Generate machine-readable drift report.
- Owner: Security Engineer
- Effort: 1-2 hours

3. Generate human-readable summary report.
- Owner: Security Engineer
- Effort: 1 hour

## Exit Criteria

- Drift outputs clearly classify parser state as missingInRepo, missingInWorkspace, changed, or unchanged.
- Reports are stable and reproducible.

## Evidence

- Latest classification totals:
	- `totalAliases: 4`
	- `missingInRepo: 3`
	- `missingInWorkspace: 1`
	- `changed: 0`
	- `unchanged: 0`
- Repeated run verification passed:
	- JSON report hash stable across consecutive runs.
	- Markdown report hash stable across consecutive runs.
- Reproducibility fix applied:
	- Removed run-varying timestamps from report content so file output remains byte-stable.
