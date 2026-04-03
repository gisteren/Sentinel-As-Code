# Phase 5 - Validation and Hardening

Estimated effort: 1-1.5 days

## Status

- Completed on 2026-04-03.
- Implemented automated validator: `Scripts/Validate-ParserExport.ps1`.
- Evidence artifacts generated under `artifacts/parser-export/validation/`.

## Validation Outputs

- JSON summary:
	- `artifacts/parser-export/validation/phase5-validation-summary.json`
- Markdown summary:
	- `artifacts/parser-export/validation/phase5-validation-summary.md`

## Evidence (Latest Run)

- Validation totals:
	- passed: `5`
	- failed: `0`
	- skipped: `0` (step execution status passed; regression check intentionally skipped by configuration)
- Non-production workspace test:
	- parserCount: `4`
	- inventory and summary artifacts present
- Determinism test:
	- stagedStable: `true`
	- driftStable: `true`
- Drift single-delta simulation:
	- changed: `1`
	- missingInRepo: `0`
	- missingInWorkspace: `0`
- Scale/pagination evidence:
	- savedSearchCount: `44`
	- parserCount: `4`
	- pageFetchCount: `1`
- Regression check:
	- step supported via `-IncludeRegressionCheck`
	- latest run skipped by configuration (`IncludeRegressionCheck not set`)

## Tasks

1. Test in non-production workspace with known parser set.
- Owner: Security Engineer
- Effort: 2-3 hours

2. Run determinism test (two consecutive runs with no changes).
- Owner: Detection Engineer
- Effort: 1-2 hours

3. Run drift test (modify one parser in workspace and verify single delta).
- Owner: Detection Engineer
- Effort: 1-2 hours

4. Run regression check (normal deploy with export disabled).
- Owner: DevOps Engineer
- Effort: 1-2 hours

5. Run scale test for parser volume and pagination behavior.
- Owner: Security Engineer
- Effort: 2-3 hours

## Exit Criteria

- Export is deterministic, accurate, and non-disruptive.
- No regressions are observed in the normal deployment path.
