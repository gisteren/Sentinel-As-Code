# Parser Export Handoff

## Last Updated

- Date: 2026-04-03
- Repository: Sentinel-As-Code
- Active branch: feature/parser-export
- Default branch: main
- Working area focus: parser export implementation under Scripts and Documentation/ParserExportPlan

## Running Change Log

- 2026-04-03 | Phase 6 documentation and rollout completed.
  - Updated `Documentation/ParserExportPlan/Phase-6-Documentation-and-Rollout.md` with:
    - operator artifact review workflow
    - conflict policy and escalation path
    - team handover and go-live checklist
    - explicit evidence section
  - Added parser export runbook section to `Scripts/README.md` for operations handover.
- 2026-04-03 | Phase 5 implemented and validated first.
  - Added `Scripts/Validate-ParserExport.ps1` to automate validation/hardening checks.
  - Generated evidence artifacts:
    - `artifacts/parser-export/validation/phase5-validation-summary.json`
    - `artifacts/parser-export/validation/phase5-validation-summary.md`
  - Latest validation totals:
    - passed: `5`
    - failed: `0`
    - skipped: `0` (regression sub-check intentionally skipped by config)
  - Key evidence:
    - non-prod export test passed (`parserCount=4`)
    - determinism passed (`stagedStable=true`, `driftStable=true`)
    - single-delta drift simulation passed (`changed=1`, others `0`)
    - scale/pagination evidence captured (`savedSearchCount=44`, `pageFetchCount=1`)
- 2026-04-03 | Phase 3 concluded and evidence captured.
  - Verified drift classifications are emitted correctly via `Scripts/Compare-ParserDrift.ps1`.
  - Verified reports are reproducible across repeated runs after removing run-varying timestamps from report content.
  - Evidence artifacts:
    - `artifacts/parser-export/parser-drift-report.json`
    - `artifacts/parser-export/parser-drift-report.md`
  - Latest totals:
    - totalAliases: `4`
    - missingInRepo: `3`
    - missingInWorkspace: `1`
    - changed: `0`
    - unchanged: `0`
- 2026-04-03 | Phase 3 drift script gained configurable report path formatting.
  - `Scripts/Compare-ParserDrift.ps1` now supports `-PathMode Absolute|Relative`.
  - Added `-RelativePathBase` to rebase relative report paths onto a supplied prefix.
  - Example:
    - `pwsh -File ./Scripts/Compare-ParserDrift.ps1 -PathMode Relative -RelativePathBase "/rebased-root"`
- 2026-04-03 | Phase 3 started with standalone drift script.
  - Added new script: `Scripts/Compare-ParserDrift.ps1`.
  - Script compares staged parser YAML vs repo parser YAML by `functionAlias` and canonical SHA-256 hash.
  - Drift classifications emitted: `missingInRepo`, `missingInWorkspace`, `changed`, `unchanged`.
  - Reports generated to:
    - `artifacts/parser-export/parser-drift-report.json` (machine-readable)
    - `artifacts/parser-export/parser-drift-report.md` (human-readable)
  - Latest run result:
    - totalAliases: `4`
    - missingInRepo: `3`
    - missingInWorkspace: `1`
    - changed: `0`
    - unchanged: `0`
- 2026-04-03 | Optional -IncludeAllSavedSearches parameter added to export script.
  - New parameter `-IncludeAllSavedSearches` exports complete manifest of all saved searches.
  - Separate output file: `artifacts/parser-export/saved-searches-inventory.json` (does not alter `parser-inventory.json`).
  - Each entry includes `isParser` boolean flag to distinguish parsers from other saved search types.
  - Test run results (with `-IncludeAllSavedSearches`):
    - Total saved searches: `44`
    - Parser-backed entries: `4`
    - Non-parser entries: `40`
    - Non-parser categories: `Hunting Queries` (1), `Log Management` (31), `General Exploration` (8)
  - Example usage:
    - `pwsh -File ./Scripts/Export-Parsers.ps1 -ResourceGroup "Sentinel" -Workspace "law-sentinel" -IncludeAllSavedSearches`
- 2026-04-03 | Phase 2 started and core implementation completed.
  - `Scripts/Export-Parsers.ps1` now performs canonical mapping + deterministic YAML staging export.
  - Added `-StagingPath` parameter (default: `artifacts/parser-export/staged/Parsers`).
  - Added required-field schema checks for staged models (`id`, `name`, `category`, `functionAlias`, `query`).
  - Added deterministic filename collision handling to prevent overwrite (`<alias>.yaml`, `<alias>.2.yaml`, etc.).
  - Added Phase 2 summary artifact:
    - `artifacts/parser-export/parser-phase2-summary.json`
  - Latest write test succeeded (`ResourceGroup=Sentinel`, `Workspace=law-sentinel`):
    - staged YAML files written: `4`
    - invalid models: `0`
- 2026-04-03 | Phase 1 formally marked complete.
  - Criteria met: auth, retrieval, pagination, parser filtering, WhatIf validation, and non-WhatIf artifact generation.
  - Artifacts confirmed:
    - `artifacts/parser-export/parser-inventory.json`
    - `artifacts/parser-export/parser-summary.json`
  - Auto handoff logic was removed from `Scripts/Export-Parsers.ps1` by request.
- 2026-04-03 | AutoKeep added to parser export script.
  - `Scripts/Export-Parsers.ps1` now auto-updates `Documentation/ParserExportPlan/HANDOFF.md` after each run.
  - Auto entry includes: status, mode (WhatIf/Write), resource group/workspace, saved search count, parser count, and artifact paths.
  - Saved-search/page counters are persisted for logging via script-scoped fields.
  - Runtime verification of AutoKeep behavior is pending because the follow-up test run was skipped.
- 2026-04-03 | Phase 1 export executed without WhatIf and wrote artifacts.
  - Command executed:
    - `pwsh -NoLogo -NoProfile -File ./Scripts/Export-Parsers.ps1 -ResourceGroup "Sentinel" -Workspace "law-sentinel"`
  - Result summary:
    - Saved searches retrieved: `44`.
    - Parser-backed entries exported: `4`.
    - Wrote `artifacts/parser-export/parser-inventory.json`.
    - Wrote `artifacts/parser-export/parser-summary.json`.
    - Completed successfully.
- 2026-04-03 | Phase 1 smoke test succeeded in Codespaces (WhatIf).
  - Fixed script bug in `Scripts/Export-Parsers.ps1` banner logging (`Write-PipelineMessage ('=' * 60)`), which previously caused positional parameter error.
  - Executed command:
    - `pwsh -NoLogo -NoProfile -File ./Scripts/Export-Parsers.ps1 -ResourceGroup "Sentinel" -Workspace "law-sentinel" -WhatIf`
  - Result summary:
    - Auth succeeded using existing Az context.
    - Subscription: `0a58b619-6d26-4c5e-8bd4-0a7edb3c18cd`.
    - Saved searches retrieved: `44`.
    - Parser-backed entries found: `4`.
    - WhatIf confirmed artifact target: `artifacts/parser-export/`.
    - Exit path completed successfully.
- 2026-04-03 | Export script test attempted in GitHub Codespaces.
  - Local validation passed: script help/parameter binding works via `pwsh -File ./Scripts/Export-Parsers.ps1 -?`.
  - Live auth test remains blocked in this terminal path because interactive `Connect-AzAccount` could not complete (terminal closed on device auth attempt).
  - No Azure CLI (`az`) detected; no `AZURE_*` or `ARM_*` auth environment variables present for headless login.
  - Next required step for full smoke test: authenticate from an interactive PowerShell session, then run script with real `-ResourceGroup` and `-Workspace`.
- 2026-04-03 | Session context clarified: execution environment is GitHub Codespaces.
  - Treat shell, package installs, and auth troubleshooting as Codespaces/container scoped.
- 2026-04-03 | Environment changed; PowerShell + Az.Accounts installed and verified.
  - Initial check result: `pwsh` missing (`command not found`).
  - `apt-get update` initially failed due invalid Yarn signing key; resolved by disabling source file: `/etc/apt/sources.list.d/yarn.list` -> `/etc/apt/sources.list.d/yarn.list.disabled`.
  - Installed PowerShell from Microsoft Ubuntu repo: package `powershell` version `7.6.0-1.deb`.
  - Installed module: `Az.Accounts` version `5.3.3` in current-user scope.
  - Verification commands:
    - `pwsh -NoLogo -NoProfile -Command "$PSVersionTable.PSVersion"`
    - `pwsh -NoLogo -NoProfile -Command "Get-Module -ListAvailable Az.Accounts | Select-Object Name,Version,Path"`
    - `pwsh -NoLogo -NoProfile -Command "Import-Module Az.Accounts; (Get-Module Az.Accounts).Version.ToString()"`
  - Current status: dependency blocker for Phase 1 auth testing is cleared.
- 2026-04-03 | Handoff expanded into reset-safe memory dump.
  - Added environment snapshot, blocker tracking, triage flow, and resume checklist.
  - Added Phase 2 readiness checklist and artifact-preservation guidance.
- Update rule:
  - Append newest entries at top of this section.
  - Include date, what changed, why, and any blockers/results.
  - Record command snippets for any critical reproducible action.

## Branch

- Current working branch: `feature/parser-export`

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
- Captured handoff baseline in this file for session recovery.

## Current Script Scope

- `Scripts/Export-Parsers.ps1` now covers Phase 1 + Phase 2.
- It does:
  - Azure auth via `Az.Accounts`
  - ARM token acquisition
  - GET saved searches from workspace
  - filter parser-backed entries by `properties.functionAlias`
  - handle `nextLink` pagination
  - write read-only inventory artifacts to `artifacts/parser-export/`:
    - `parser-inventory.json`
    - `parser-summary.json`
  - normalize parser models to canonical YAML shape
  - stage parser YAML exports under `artifacts/parser-export/staged/Parsers/`
  - validate required parser fields before staging
  - write Phase 2 summary artifact:
    - `parser-phase2-summary.json`
  - support `-WhatIf`
  - return exit codes:
    - `0` success
    - `10` auth failure
    - `1` general failure
- It does not yet do:
  - pipeline integration
  - PR automation

## Standalone Script Scope

- `Scripts/Compare-ParserDrift.ps1` covers Phase 3.
- It does:
  - compare staged parser YAML against repo parser YAML by `functionAlias`
  - compare canonical SHA-256 hashes
  - emit `missingInRepo`, `missingInWorkspace`, `changed`, and `unchanged`
  - write drift reports to `artifacts/parser-export/`
  - support absolute/relative path rendering in reports

## Environment Snapshot

- OS context used in this work: Linux (dev container, Ubuntu 24.04.3 LTS).
- Runtime host context: GitHub Codespaces.
- PowerShell script target runtime: `pwsh`.
- Primary dependency for auth path in Phase 1: `Az.Accounts`.
- `Az.Accounts` dependency issue has been resolved in this environment.

## Important File References

- Export script: `Scripts/Export-Parsers.ps1`
- Existing parser deploy logic for reference: `Scripts/Deploy-CustomContent.ps1`
- Example parser schema: `Parsers/Security/UnifiedSignInLogs.yaml`
- Planning docs: `Documentation/ParserExportPlan/`

## Testing Status

- Initial runtime testing was blocked until `Az.Accounts` and `pwsh` were installed in Codespaces.
- Live tests now completed successfully:
  - WhatIf execution completed successfully.
  - Non-WhatIf execution completed successfully.
- Latest non-WhatIf output:
  - saved searches retrieved: `44`
  - parser-backed entries exported: `4`
  - artifacts written under `artifacts/parser-export/`
- Phase 2 validation results:
  - staged YAML files written: `4`
  - schema validation invalid count: `0`
  - deterministic output check passed (stable file hashes across repeated runs)
  - YAML parse validation passed (`ERRORS=0`)

## Known Blockers and Hypotheses

- No active blocker for Phase 1.
- Previous dependency blocker (`Az.Accounts`) is resolved.

## Resume Fast Path (After Chat Reset)

1. Confirm branch and repo state:
  - `git branch --show-current`
  - `git status`
2. Verify PowerShell and module availability:
  - `pwsh -NoLogo -NoProfile -Command "$PSVersionTable.PSVersion"`
  - `pwsh -NoLogo -NoProfile -Command "Get-Module -ListAvailable Az.Accounts | Select-Object Name,Version,Path"`
3. If missing, attempt module bootstrap/install:
  - `pwsh -NoLogo -NoProfile -Command "Install-PackageProvider -Name NuGet -Force -Scope CurrentUser"`
  - `pwsh -NoLogo -NoProfile -Command "Set-PSRepository -Name PSGallery -InstallationPolicy Trusted"`
  - `pwsh -NoLogo -NoProfile -Command "Install-Module Az.Accounts -Scope CurrentUser -Force -AllowClobber"`
4. Authenticate and run smoke test:
  - `pwsh -NoLogo -NoProfile`
  - `Connect-AzAccount`
  - `pwsh -File .\Scripts\Export-Parsers.ps1 -ResourceGroup "<sentinel-rg>" -Workspace "<workspace-name>" -WhatIf`
5. Confirm artifact output appears under:
  - `artifacts/parser-export/parser-inventory.json`
  - `artifacts/parser-export/parser-summary.json`
6. If smoke test succeeds, proceed to Phase 2 implementation.

## If Install Fails Again (Triage Order)

1. Capture full error text from install command.
2. Check PSGallery connectivity from container.
3. Update or reinstall `PowerShellGet` and `PackageManagement` in current user scope.
4. Retry install with explicit repository and verbose logging.
5. Only after environment issues are ruled out, reassess script logic.

## Artifacts and Evidence to Preserve

- Any install error output from failed `Install-Module` attempts.
- Output of `Get-Module -ListAvailable Az.Accounts`.
- Output/logs from first successful `-WhatIf` run.
- Generated files under `artifacts/parser-export/` from smoke test.

## Suggested Next Steps

1. Start Phase 4 pipeline integration.
2. Then proceed to Phase 7 PR automation (optional).

## Phase 2 Implementation Checklist (Completed)

- Define canonical mapping from API parser objects to repo parser schema.
- Implement deterministic field ordering and normalization rules.
- Export normalized parser YAML into a staging/output folder.
- Add idempotency checks to ensure repeated exports are stable.
- Add a compact run summary (counts, changed/new/skipped, warnings).

## Notes For The Next Chat

- Continue parser export work from Phase 4 (pipeline integration), then optionally Phase 7.
- The docs in `Documentation/ParserExportPlan/` are the agreed implementation plan.
- If Azure auth fails again, troubleshoot module installation first before changing script logic.
- Use this file as the source-of-truth handoff state before making further implementation changes.