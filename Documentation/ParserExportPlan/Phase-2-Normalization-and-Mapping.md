# Phase 2 - Normalization and Mapping

Estimated effort: 1-1.5 days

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
