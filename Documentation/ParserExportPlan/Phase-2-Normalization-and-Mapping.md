# Phase 2 - Normalization and Mapping

Estimated effort: 1-1.5 days

## Status

- Completed on 2026-04-03.
- Implemented in `Scripts/Export-Parsers.ps1` and validated with WhatIf + Write runs.

## Implemented Mapping (Canonical YAML)

- Output key order is deterministic:
	1. `id`
	2. `name`
	3. `description`
	4. `category`
	5. `functionAlias`
	6. `query`
- Field mapping rules:
	- `id` <- `functionAlias` (fallback: source `id`)
	- `name` <- source `displayName`/`name` (fallback: `id`)
	- `description` <- source `description` (fallback generated text)
	- `category` <- source `category` (fallback: `Uncategorized`)
	- `functionAlias` <- source `functionAlias`
	- `query` <- source `query`
- Text normalization:
	- Normalize line endings to LF.
	- Trim trailing whitespace per line.
	- Emit stable multiline YAML block scalars for `description` and `query`.

## Staging Output

- Staged YAML export location:
	- `artifacts/parser-export/staged/Parsers/<Category>/<FunctionAlias>.yaml`
- Collision handling:
	- If duplicate aliases map to the same path, deterministic suffixing is applied (for example `.2`) to avoid overwrite.

## Validation

- Added schema validation checks prior to write:
	- required: `id`, `name`, `category`, `functionAlias`, `query`
- Validation outcomes are captured in:
	- `artifacts/parser-export/parser-phase2-summary.json`

## Tasks

1. Map workspace parser objects to canonical repo YAML shape.
- Owner: Detection Engineer
- Effort: 3-4 hours

2. Implement deterministic normalization (line endings, key order, whitespace).
- Owner: Detection Engineer
- Effort: 2-3 hours

3. Write exports to a staging output folder (no direct overwrite of repo parser files).
- Owner: Security Engineer
- Effort: 1-2 hours

4. Add schema validation for exported YAML.
- Owner: Detection Engineer
- Effort: 1-2 hours

## Exit Criteria

- Exported YAML is deterministic and parseable.
- Canonical mapping is documented and consistent across runs.

## Evidence

- Write run generated staged YAML files and summary report.
- Validation summary showed `invalidCount: 0` for latest run.
- Repeated run hash comparison confirmed deterministic staged outputs.
- YAML parse validation succeeded across staged files (`ERRORS=0`).
