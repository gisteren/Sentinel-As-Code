# Phase 6 - Documentation and Rollout

Estimated effort: 0.5 day

## Status

- Completed on 2026-04-03.
- Operator workflow, conflict policy, escalation path, and go-live checklist documented.

## Operator Artifact Review Workflow

1. Run parser export:
	 - `pwsh -NoLogo -NoProfile -File ./Scripts/Export-Parsers.ps1 -ResourceGroup "<rg>" -Workspace "<workspace>"`
2. Review parser inventory artifacts:
	 - `artifacts/parser-export/parser-inventory.json`
	 - `artifacts/parser-export/parser-summary.json`
3. Review staged parser YAML output:
	 - `artifacts/parser-export/staged/Parsers/**`
4. Run drift reporting:
	 - `pwsh -NoLogo -NoProfile -File ./Scripts/Compare-ParserDrift.ps1`
5. Review drift reports:
	 - `artifacts/parser-export/parser-drift-report.json`
	 - `artifacts/parser-export/parser-drift-report.md`
6. If validating before release, run hardening validation:
	 - `pwsh -NoLogo -NoProfile -File ./Scripts/Validate-ParserExport.ps1 -ResourceGroup "<rg>" -Workspace "<workspace>"`

## Conflict Policy and Escalation Path

- Classification policy:
	- `missingInRepo`: parser exists in workspace export, no repo equivalent.
	- `missingInWorkspace`: parser exists in repo, missing from workspace export.
	- `changed`: parser exists in both locations but canonical hash differs.
	- `unchanged`: parser exists in both locations and canonical hash matches.
- Operational handling:
	- `missingInRepo`: Detection Engineer triages whether parser should be onboarded into repo.
	- `missingInWorkspace`: Security Engineer confirms intentional retirement vs deployment drift.
	- `changed`: Detection Engineer and Security Engineer review query/metadata diff and decide source of truth.
	- `unchanged`: no action.
- Escalation path:
	- If ownership or source-of-truth is unclear within one review cycle, escalate to Reviewer for arbitration.
	- If production-impacting parser drift is detected, escalate to DevOps Engineer and Security Engineer for immediate mitigation.

## Team Handover and Go-Live Checklist

- Environment and access:
	- `pwsh` available in runner environment.
	- `Az.Accounts` available and importable.
	- Workspace access verified for target service identity.
- Export pipeline readiness:
	- Phase 1 export run succeeds in target non-prod environment.
	- Phase 2 staged YAML is generated and parseable.
	- Phase 3 drift reports generated and reproducible.
	- Phase 5 validation summary shows no failures.
- Runbook readiness:
	- On-call/support has links to artifact locations.
	- Conflict policy and escalation contacts acknowledged.
	- Rollback/retry command snippets documented in runbook.
- Go-live sign-off:
	- Detection Engineer sign-off.
	- Security Engineer sign-off.
	- DevOps Engineer sign-off.
	- Reviewer approval recorded.

## Tasks

1. Document artifact review workflow for operators.
- Owner: DevOps Engineer
- Effort: 1 hour

2. Document conflict policy and escalation path.
- Owner: Security Engineer
- Effort: 1 hour

3. Create team handover and go-live checklist.
- Owner: DevOps Engineer + Detection Engineer
- Effort: 1 hour

## Exit Criteria

- Support and engineering teams can operate the export flow without tribal knowledge.
- Rollout checklist is complete and approved.

## Evidence

- Operator workflow documented in this file with concrete commands and artifact paths.
- Conflict policy and escalation ownership documented in this file.
- Go-live checklist documented and ready for sign-off execution.
- Supporting implementation artifacts available:
	- `Scripts/Export-Parsers.ps1`
	- `Scripts/Compare-ParserDrift.ps1`
	- `Scripts/Validate-ParserExport.ps1`
