# Parser Export Handoff

## Branch

- Working branch created: `feature/parser-export`

## What Was Done

- Added planning docs under `Documentation/ParserExportPlan/`:
  - `README.md`
  - `Phase-0-Setup-and-Alignment.md`
  - `Phase-1-Export-Script-Foundation.md`
  - `Phase-2-Normalization-and-Mapping.md`
  - `Phase-3-Drift-Reporting.md`
  - `Phase-4-Pipeline-Integration.md`
  - `Phase-5-Validation-and-Hardening.md`
  - `Phase-6-Documentation-and-Rollout.md`
  - `Phase-7-PR-Automation-Optional.md`
- Implemented Phase 1 script: `Scripts/Export-Parsers.ps1`
- Validated `Scripts/Export-Parsers.ps1` with editor diagnostics: no syntax/errors reported.

## Current Script Scope

- `Scripts/Export-Parsers.ps1` is Phase 1 only.
- It does:
  - Azure auth via `Az.Accounts`
  - ARM token acquisition
  - GET saved searches from workspace
  - filter parser-backed entries by `properties.functionAlias`
  - handle `nextLink` pagination
  - write read-only inventory artifacts to `artifacts/parser-export/`:
    - `parser-inventory.json`
    - `parser-summary.json`
  - support `-WhatIf`
  - return exit codes:
    - `0` success
    - `10` auth failure
    - `1` general failure
- It does not yet do:
  - YAML normalization/export to canonical parser files
  - drift comparison against `Parsers/**`
  - pipeline integration
  - PR automation

## Important File References

- Export script: `Scripts/Export-Parsers.ps1`
- Existing parser deploy logic for reference: `Scripts/Deploy-CustomContent.ps1`
- Example parser schema: `Parsers/Security/UnifiedSignInLogs.yaml`
- Planning docs: `Documentation/ParserExportPlan/`

## Testing Status

- Real runtime test was blocked because `Az.Accounts` was not available in the current environment at the time.
- User attempted `Install-Module Az.Accounts -Scope CurrentUser -Force` and it exited with code `1`.
- No successful live test against Azure has been completed yet.

## Suggested Next Steps

1. Resolve `Az.Accounts` installation/import on the new system.
2. Authenticate with `Connect-AzAccount`.
3. Run a dry-run smoke test:
   `pwsh -File .\Scripts\Export-Parsers.ps1 -ResourceGroup "<sentinel-rg>" -Workspace "<workspace-name>" -WhatIf`
4. If the smoke test passes, implement Phase 2:
   - canonical parser mapping
   - deterministic normalization
   - YAML export to staging folder
5. Then implement Phase 3 drift reporting.

## Notes For The Next Chat

- Continue parser export work from testing/fixing `Scripts/Export-Parsers.ps1`, then move to Phase 2.
- The docs in `Documentation/ParserExportPlan/` are the agreed implementation plan.
- If Azure auth fails again, troubleshoot module installation first before changing script logic.