<#
.SYNOPSIS
    Runs Phase 5 validation and hardening checks for parser export.

.DESCRIPTION
    Automates validation tasks for parser export and drift reporting:
    - Non-production workspace export run
    - Determinism check across consecutive runs
    - Drift single-delta simulation check
    - Optional regression check against Deploy-CustomContent path
    - Scale/pagination evidence capture

.PARAMETER ResourceGroup
    Resource group containing the target Log Analytics workspace.

.PARAMETER Workspace
    Log Analytics workspace name.

.PARAMETER BasePath
    Optional repository root path. Defaults to the parent of the Scripts folder.

.PARAMETER OutputPath
    Optional output folder for validation artifacts.
    Defaults to '<BasePath>/artifacts/parser-export/validation'.

.PARAMETER Region
    Optional Azure region for Deploy-CustomContent regression check.

.PARAMETER IncludeRegressionCheck
    When specified, runs regression check using Deploy-CustomContent.ps1 in WhatIf mode.

.PARAMETER WhatIf
    Dry run mode for this validator script. Validation commands are not executed.

.NOTES
    Repository: Sentinel-As-Code
    Phase: Parser Export Plan - Phase 5
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ResourceGroup,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Workspace,

    [Parameter(Mandatory = $false)]
    [string]$BasePath,

    [Parameter(Mandatory = $false)]
    [string]$OutputPath,

    [Parameter(Mandatory = $false)]
    [string]$Region,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeRegressionCheck,

    [Parameter(Mandatory = $false)]
    [switch]$WhatIf
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not $BasePath) {
    $BasePath = Split-Path $PSScriptRoot -Parent
}

if (-not $OutputPath) {
    $OutputPath = Join-Path $BasePath "artifacts/parser-export/validation"
}

$exportScript = Join-Path $BasePath "Scripts/Export-Parsers.ps1"
$driftScript = Join-Path $BasePath "Scripts/Compare-ParserDrift.ps1"
$deployScript = Join-Path $BasePath "Scripts/Deploy-CustomContent.ps1"
$parserExportOutput = Join-Path $BasePath "artifacts/parser-export"
$stagedParsersPath = Join-Path $parserExportOutput "staged/Parsers"

function Write-Message {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [Parameter(Mandatory = $false)]
        [ValidateSet("Info", "Warning", "Success")]
        [string]$Level = "Info"
    )

    switch ($Level) {
        "Info"    { Write-Host $Message }
        "Warning" { Write-Warning $Message }
        "Success" { Write-Host $Message -ForegroundColor Green }
    }
}

function Invoke-PhaseStep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Action
    )

    Write-Message "Running: $Name"
    $started = Get-Date

    try {
        $result = & $Action
        $ended = Get-Date
        return [PSCustomObject]@{
            name          = $Name
            status        = "passed"
            startedUtc    = $started.ToUniversalTime().ToString("o")
            durationSec   = [math]::Round(($ended - $started).TotalSeconds, 3)
            details       = $result
        }
    }
    catch {
        $ended = Get-Date
        return [PSCustomObject]@{
            name          = $Name
            status        = "failed"
            startedUtc    = $started.ToUniversalTime().ToString("o")
            durationSec   = [math]::Round(($ended - $started).TotalSeconds, 3)
            details       = @{
                error = $_.Exception.Message
            }
        }
    }
}

function Get-FileHashes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootPath,

        [Parameter(Mandatory = $true)]
        [string]$Pattern
    )

    if (-not (Test-Path $RootPath)) {
        return @()
    }

    $files = Get-ChildItem -Path $RootPath -Recurse -File -Filter $Pattern | Sort-Object FullName
    $out = foreach ($file in $files) {
        [PSCustomObject]@{
            path = $file.FullName
            hash = (Get-FileHash -Algorithm SHA256 -Path $file.FullName).Hash.ToLowerInvariant()
        }
    }

    return @($out)
}

function Compare-HashSets {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$Left,

        [Parameter(Mandatory = $true)]
        [array]$Right
    )

    $leftNorm = @($Left | Sort-Object path | ForEach-Object { "$($_.path)|$($_.hash)" })
    $rightNorm = @($Right | Sort-Object path | ForEach-Object { "$($_.path)|$($_.hash)" })

    if ($leftNorm.Count -ne $rightNorm.Count) {
        return $false
    }

    for ($i = 0; $i -lt $leftNorm.Count; $i++) {
        if ($leftNorm[$i] -ne $rightNorm[$i]) {
            return $false
        }
    }

    return $true
}

function New-TempFolder {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prefix
    )

    $name = "$Prefix-$([Guid]::NewGuid().ToString('N'))"
    $path = Join-Path $OutputPath $name
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    return $path
}

if (-not $WhatIf -and -not (Test-Path $OutputPath)) {
    New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
}

$steps = [System.Collections.Generic.List[object]]::new()

$steps.Add((Invoke-PhaseStep -Name "nonProdWorkspaceTest" -Action {
    if ($WhatIf) {
        return @{ skipped = $true; reason = "Validator WhatIf" }
    }

    & pwsh -NoLogo -NoProfile -File $exportScript -ResourceGroup $ResourceGroup -Workspace $Workspace | Out-Null

    $inventoryPath = Join-Path $parserExportOutput "parser-inventory.json"
    $summaryPath = Join-Path $parserExportOutput "parser-summary.json"

    if (-not (Test-Path $inventoryPath)) { throw "Missing parser-inventory.json" }
    if (-not (Test-Path $summaryPath)) { throw "Missing parser-summary.json" }

    $inventory = Get-Content -Path $inventoryPath -Raw | ConvertFrom-Json

    return @{
        parserCount = @($inventory).Count
        inventoryPath = $inventoryPath
        summaryPath = $summaryPath
    }
}))

$steps.Add((Invoke-PhaseStep -Name "determinismTest" -Action {
    if ($WhatIf) {
        return @{ skipped = $true; reason = "Validator WhatIf" }
    }

    & pwsh -NoLogo -NoProfile -File $exportScript -ResourceGroup $ResourceGroup -Workspace $Workspace | Out-Null
    & pwsh -NoLogo -NoProfile -File $driftScript | Out-Null

    $run1Staged = Get-FileHashes -RootPath $stagedParsersPath -Pattern "*.yaml"
    $run1Drift = Get-FileHashes -RootPath $parserExportOutput -Pattern "parser-drift-report.*"

    & pwsh -NoLogo -NoProfile -File $exportScript -ResourceGroup $ResourceGroup -Workspace $Workspace | Out-Null
    & pwsh -NoLogo -NoProfile -File $driftScript | Out-Null

    $run2Staged = Get-FileHashes -RootPath $stagedParsersPath -Pattern "*.yaml"
    $run2Drift = Get-FileHashes -RootPath $parserExportOutput -Pattern "parser-drift-report.*"

    $stagedStable = Compare-HashSets -Left $run1Staged -Right $run2Staged
    $driftStable = Compare-HashSets -Left $run1Drift -Right $run2Drift

    if (-not $stagedStable) { throw "Staged parser YAML output is not deterministic" }
    if (-not $driftStable) { throw "Drift reports are not deterministic" }

    return @{
        stagedFileCount = $run1Staged.Count
        driftFileCount = $run1Drift.Count
        stagedStable = $stagedStable
        driftStable = $driftStable
    }
}))

$steps.Add((Invoke-PhaseStep -Name "driftSingleDeltaSimulation" -Action {
    if ($WhatIf) {
        return @{ skipped = $true; reason = "Validator WhatIf" }
    }

    $tempRoot = New-TempFolder -Prefix "drift-sim"
    $repoTemp = Join-Path $tempRoot "repo"
    $stagedTemp = Join-Path $tempRoot "staged"
    $outTemp = Join-Path $tempRoot "out"
    New-Item -ItemType Directory -Path $repoTemp -Force | Out-Null
    New-Item -ItemType Directory -Path $stagedTemp -Force | Out-Null
    New-Item -ItemType Directory -Path $outTemp -Force | Out-Null

    $sourceFiles = Get-ChildItem -Path $stagedParsersPath -Recurse -File -Filter "*.yaml" | Sort-Object FullName
    if ($sourceFiles.Count -eq 0) {
        throw "No staged parser YAML files found for drift simulation"
    }

    foreach ($source in $sourceFiles) {
        $relative = [System.IO.Path]::GetRelativePath($stagedParsersPath, $source.FullName)
        $repoTarget = Join-Path $repoTemp $relative
        $stagedTarget = Join-Path $stagedTemp $relative
        New-Item -ItemType Directory -Path (Split-Path $repoTarget -Parent) -Force | Out-Null
        New-Item -ItemType Directory -Path (Split-Path $stagedTarget -Parent) -Force | Out-Null
        Copy-Item -Path $source.FullName -Destination $repoTarget -Force
        Copy-Item -Path $source.FullName -Destination $stagedTarget -Force
    }

    $toModify = Get-ChildItem -Path $stagedTemp -Recurse -File -Filter "*.yaml" | Select-Object -First 1
    Add-Content -Path $toModify.FullName -Value "# drift-simulation-single-delta"

    & pwsh -NoLogo -NoProfile -File $driftScript -StagedPath $stagedTemp -RepoParsersPath $repoTemp -OutputPath $outTemp | Out-Null

    $driftJsonPath = Join-Path $outTemp "parser-drift-report.json"
    if (-not (Test-Path $driftJsonPath)) {
        throw "Missing simulated drift report output"
    }

    $report = Get-Content -Path $driftJsonPath -Raw | ConvertFrom-Json
    $changed = [int]$report.totals.changed
    $missingInRepo = [int]$report.totals.missingInRepo
    $missingInWorkspace = [int]$report.totals.missingInWorkspace

    if ($changed -ne 1 -or $missingInRepo -ne 0 -or $missingInWorkspace -ne 0) {
        throw "Expected single changed delta only; got changed=$changed missingInRepo=$missingInRepo missingInWorkspace=$missingInWorkspace"
    }

    return @{
        changed = $changed
        missingInRepo = $missingInRepo
        missingInWorkspace = $missingInWorkspace
        simulationReportPath = $driftJsonPath
    }
}))

$steps.Add((Invoke-PhaseStep -Name "scaleAndPaginationEvidence" -Action {
    if ($WhatIf) {
        return @{ skipped = $true; reason = "Validator WhatIf" }
    }

    $output = & pwsh -NoLogo -NoProfile -File $exportScript -ResourceGroup $ResourceGroup -Workspace $Workspace 2>&1
    $allText = [string]::Join("`n", @($output | ForEach-Object { "$($_)" }))

    $pageFetchCount = ([regex]::Matches($allText, "Fetching page")).Count
    $savedSearchMatch = [regex]::Match($allText, "Retrieved\s+(\d+)\s+saved search")
    $parserMatch = [regex]::Match($allText, "Found\s+(\d+)\s+parser-backed")

    $savedSearchCount = if ($savedSearchMatch.Success) { [int]$savedSearchMatch.Groups[1].Value } else { -1 }
    $parserCount = if ($parserMatch.Success) { [int]$parserMatch.Groups[1].Value } else { -1 }

    if ($pageFetchCount -lt 1) {
        throw "Did not observe pagination page fetch logging"
    }
    if ($savedSearchCount -lt 0 -or $parserCount -lt 0) {
        throw "Could not parse saved search/parser counts from export output"
    }

    return @{
        pageFetchCount = $pageFetchCount
        savedSearchCount = $savedSearchCount
        parserCount = $parserCount
    }
}))

$steps.Add((Invoke-PhaseStep -Name "regressionCheckNormalDeployPath" -Action {
    if (-not $IncludeRegressionCheck) {
        return @{ skipped = $true; reason = "IncludeRegressionCheck not set" }
    }
    if ([string]::IsNullOrWhiteSpace($Region)) {
        throw "Region is required when IncludeRegressionCheck is set"
    }
    if (-not (Test-Path $deployScript)) {
        throw "Deploy-CustomContent script not found"
    }
    if ($WhatIf) {
        return @{ skipped = $true; reason = "Validator WhatIf" }
    }

    & pwsh -NoLogo -NoProfile -File $deployScript -ResourceGroup $ResourceGroup -Workspace $Workspace -Region $Region -WhatIf | Out-Null

    return @{
        executed = $true
        mode = "WhatIf"
    }
}))

$passed = @($steps | Where-Object { $_.status -eq "passed" }).Count
$failed = @($steps | Where-Object { $_.status -eq "failed" }).Count
$skipped = @($steps | Where-Object {
    $_.PSObject.Properties.Name -contains 'details' -and
    $null -ne $_.details -and
    $_.details.PSObject.Properties.Name -contains 'skipped' -and
    $_.details.skipped -eq $true
}).Count

$summary = [PSCustomObject]@{
    validationVersion = "phase5-v1"
    resourceGroup = $ResourceGroup
    workspace = $Workspace
    outputPath = $OutputPath
    totals = [PSCustomObject]@{
        passed = $passed
        failed = $failed
        skipped = $skipped
        total = $steps.Count
    }
    steps = @($steps)
}

if ($WhatIf) {
    Write-Message "[WhatIf] Validation summary would be written under: $OutputPath" -Level Info
    Write-Message "[WhatIf] Planned steps: $($steps.Count)" -Level Info
    exit 0
}

$jsonPath = Join-Path $OutputPath "phase5-validation-summary.json"
$mdPath = Join-Path $OutputPath "phase5-validation-summary.md"

$summary | ConvertTo-Json -Depth 10 | Set-Content -Path $jsonPath -Encoding UTF8

$mdLines = [System.Collections.Generic.List[string]]::new()
$mdLines.Add("# Phase 5 Validation Summary")
$mdLines.Add("")
$mdLines.Add("## Totals")
$mdLines.Add("")
$mdLines.Add("- passed: $passed")
$mdLines.Add("- failed: $failed")
$mdLines.Add("- skipped: $skipped")
$mdLines.Add("- total: $($steps.Count)")
$mdLines.Add("")
$mdLines.Add("## Steps")
$mdLines.Add("")
$mdLines.Add("| step | status | durationSec |")
$mdLines.Add("|---|---|---:|")
foreach ($step in $steps) {
    $mdLines.Add("| $($step.name) | $($step.status) | $($step.durationSec) |")
}

Set-Content -Path $mdPath -Value ([string]::Join("`n", $mdLines) -replace "`r`n", "`n") -Encoding UTF8

if ($failed -gt 0) {
    Write-Message "Phase 5 validation completed with failures. See: $jsonPath" -Level Warning
    exit 1
}

Write-Message "Phase 5 validation completed successfully." -Level Success
Write-Message "Wrote JSON summary: $jsonPath" -Level Success
Write-Message "Wrote Markdown summary: $mdPath" -Level Success
exit 0
