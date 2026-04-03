<#
.SYNOPSIS
    Compares staged parser exports against repository parser files.

.DESCRIPTION
    Phase 3 drift reporting script for parser export.
    This script compares staged parser YAML files with repository parser YAML files
    using functionAlias + canonical content hash, then emits machine-readable and
    human-readable drift reports.

.PARAMETER BasePath
    Optional repository root path. Defaults to the parent of the Scripts folder.

.PARAMETER StagedPath
    Optional path containing staged parser YAML files.
    Defaults to '<BasePath>/artifacts/parser-export/staged/Parsers'.

.PARAMETER RepoParsersPath
    Optional path containing repository parser YAML files.
    Defaults to '<BasePath>/Parsers'.

.PARAMETER OutputPath
    Optional output folder for drift reports.
    Defaults to '<BasePath>/artifacts/parser-export'.

.PARAMETER PathMode
    Controls how paths are emitted in report items.
    - Absolute: emit full filesystem paths.
    - Relative: emit paths relative to BasePath.

.PARAMETER RelativePathBase
    Optional prefix applied to relative report paths when PathMode is Relative.
    Example: with Relative path 'Parsers/Security/Foo.yaml' and RelativePathBase
    '/repo-root', emitted path becomes '/repo-root/Parsers/Security/Foo.yaml'.

.PARAMETER WhatIf
    Dry run mode. Computes drift but does not write report files.

.NOTES
    Repository: Sentinel-As-Code
    Phase: Parser Export Plan - Phase 3
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$BasePath,

    [Parameter(Mandatory = $false)]
    [string]$StagedPath,

    [Parameter(Mandatory = $false)]
    [string]$RepoParsersPath,

    [Parameter(Mandatory = $false)]
    [string]$OutputPath,

    [Parameter(Mandatory = $false)]
    [ValidateSet("Absolute", "Relative")]
    [string]$PathMode = "Absolute",

    [Parameter(Mandatory = $false)]
    [string]$RelativePathBase,

    [Parameter(Mandatory = $false)]
    [switch]$WhatIf
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not $BasePath) {
    $BasePath = Split-Path $PSScriptRoot -Parent
}

if (-not $OutputPath) {
    $OutputPath = Join-Path $BasePath "artifacts/parser-export"
}

if (-not $StagedPath) {
    $StagedPath = Join-Path $OutputPath "staged/Parsers"
}

if (-not $RepoParsersPath) {
    $RepoParsersPath = Join-Path $BasePath "Parsers"
}

if ($RelativePathBase -and $PathMode -ne "Relative") {
    throw "RelativePathBase can only be used when PathMode is 'Relative'."
}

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

function ConvertTo-NormalizedText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $normalized = $Text -replace "`r`n", "`n" -replace "`r", "`n"
    $lines = @($normalized.Split("`n", [System.StringSplitOptions]::None))
    $trimmed = foreach ($line in $lines) {
        $line.TrimEnd()
    }

    return ([string]::Join("`n", $trimmed)).Trim("`n")
}

function Get-CanonicalHash {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $normalized = ConvertTo-NormalizedText -Text $Text
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($normalized)
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $sha256.ComputeHash($bytes)
    }
    finally {
        $sha256.Dispose()
    }

    return ([System.BitConverter]::ToString($hashBytes) -replace "-", "").ToLowerInvariant()
}

function Get-FunctionAliasFromYaml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$YamlText
    )

    $match = [regex]::Match($YamlText, "(?m)^\s*functionAlias\s*:\s*(.+?)\s*$")
    if (-not $match.Success) {
        return ""
    }

    $value = $match.Groups[1].Value.Trim()
    if (($value.StartsWith("'") -and $value.EndsWith("'")) -or ($value.StartsWith('"') -and $value.EndsWith('"'))) {
        $value = $value.Substring(1, $value.Length - 2)
    }

    return $value.Trim()
}

function Get-ParserEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootPath,

        [Parameter(Mandatory = $true)]
        [string]$SourceName
    )

    $entries = [System.Collections.Generic.List[object]]::new()

    if (-not (Test-Path $RootPath)) {
        Write-Message "$SourceName path not found: $RootPath" -Level Warning
        return @()
    }

    $files = Get-ChildItem -Path $RootPath -Filter "*.yaml" -Recurse -File | Sort-Object FullName
    foreach ($file in $files) {
        $raw = Get-Content -Path $file.FullName -Raw -Encoding UTF8
        $alias = Get-FunctionAliasFromYaml -YamlText $raw

        if ([string]::IsNullOrWhiteSpace($alias)) {
            Write-Message "Skipping YAML with no functionAlias in ${SourceName}: $($file.FullName)" -Level Warning
            continue
        }

        $entries.Add([PSCustomObject]@{
            functionAlias = $alias
            hash          = Get-CanonicalHash -Text $raw
            path          = $file.FullName
            source        = $SourceName
        })
    }

    return @($entries)
}

function Get-RepoRelativePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $resolvedBase = (Resolve-Path -LiteralPath $BasePath).Path
    $resolvedPath = (Resolve-Path -LiteralPath $Path).Path
    $relativePath = [System.IO.Path]::GetRelativePath($resolvedBase, $resolvedPath)

    return ($relativePath -replace '\\', '/')
}

function Convert-ToReportPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if ($PathMode -eq "Absolute") {
        return $Path
    }

    $relativePath = Get-RepoRelativePath -Path $Path
    if ([string]::IsNullOrWhiteSpace($RelativePathBase)) {
        return $relativePath
    }

    return (Join-Path $RelativePathBase $relativePath) -replace '\\', '/'
}

function Compare-ByAlias {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$StagedEntries,

        [Parameter(Mandatory = $true)]
        [array]$RepoEntries
    )

    $stagedByAlias = @{}
    foreach ($entry in $StagedEntries) {
        if (-not $stagedByAlias.ContainsKey($entry.functionAlias)) {
            $stagedByAlias[$entry.functionAlias] = [System.Collections.Generic.List[object]]::new()
        }
        $stagedByAlias[$entry.functionAlias].Add($entry)
    }

    $repoByAlias = @{}
    foreach ($entry in $RepoEntries) {
        if (-not $repoByAlias.ContainsKey($entry.functionAlias)) {
            $repoByAlias[$entry.functionAlias] = [System.Collections.Generic.List[object]]::new()
        }
        $repoByAlias[$entry.functionAlias].Add($entry)
    }

    $allAliases = @($stagedByAlias.Keys + $repoByAlias.Keys | Sort-Object -Unique)

    $results = [System.Collections.Generic.List[object]]::new()

    foreach ($alias in $allAliases) {
        $stagedList = @()
        if ($stagedByAlias.ContainsKey($alias)) {
            $stagedList = @($stagedByAlias[$alias] | ForEach-Object { $_ })
        }

        $repoList = @()
        if ($repoByAlias.ContainsKey($alias)) {
            $repoList = @($repoByAlias[$alias] | ForEach-Object { $_ })
        }

        $stagedCount = Get-CollectionCount -InputObject $stagedList
        $repoCount = Get-CollectionCount -InputObject $repoList

        if ($stagedCount -gt 0 -and $repoCount -eq 0) {
            $status = "missingInRepo"
        }
        elseif ($stagedCount -eq 0 -and $repoCount -gt 0) {
            $status = "missingInWorkspace"
        }
        else {
            $stagedHashes = @($stagedList | ForEach-Object { $_.hash } | Sort-Object)
            $repoHashes = @($repoList | ForEach-Object { $_.hash } | Sort-Object)

            $isSame = $stagedHashes.Count -eq $repoHashes.Count
            if ($isSame) {
                for ($i = 0; $i -lt $stagedHashes.Count; $i++) {
                    if ($stagedHashes[$i] -ne $repoHashes[$i]) {
                        $isSame = $false
                        break
                    }
                }
            }

            $status = if ($isSame) { "unchanged" } else { "changed" }
        }

        $results.Add([PSCustomObject]@{
            functionAlias = $alias
            status        = $status
            stagedCount   = $stagedCount
            repoCount     = $repoCount
            stagedPaths   = @($stagedList | ForEach-Object { Convert-ToReportPath -Path $_.path })
            repoPaths     = @($repoList | ForEach-Object { Convert-ToReportPath -Path $_.path })
            stagedHashes  = @($stagedList | ForEach-Object { $_.hash } | Sort-Object)
            repoHashes    = @($repoList | ForEach-Object { $_.hash } | Sort-Object)
        })
    }

    return @($results)
}

function Get-CollectionCount {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $InputObject
    )

    if ($null -eq $InputObject) {
        return 0
    }

    if ($InputObject -is [System.Collections.ICollection]) {
        return $InputObject.Count
    }

    return @($InputObject).Count
}

function ConvertTo-HumanSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$Items,

        [Parameter(Mandatory = $true)]
        [psobject]$Totals
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# Parser Drift Report")
    $lines.Add("")
    $lines.Add("## Totals")
    $lines.Add("")
    $lines.Add("- totalAliases: $($Totals.totalAliases)")
    $lines.Add("- missingInRepo: $($Totals.missingInRepo)")
    $lines.Add("- missingInWorkspace: $($Totals.missingInWorkspace)")
    $lines.Add("- changed: $($Totals.changed)")
    $lines.Add("- unchanged: $($Totals.unchanged)")
    $lines.Add("")
    $lines.Add("## Details")
    $lines.Add("")
    $lines.Add("| functionAlias | status | stagedCount | repoCount |")
    $lines.Add("|---|---|---:|---:|")

    foreach ($item in ($Items | Sort-Object functionAlias)) {
        $lines.Add("| $($item.functionAlias) | $($item.status) | $($item.stagedCount) | $($item.repoCount) |")
    }

    return [string]::Join("`n", $lines) + "`n"
}

function Write-DriftReports {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$Results
    )

    $totals = [PSCustomObject]@{
        totalAliases        = $Results.Count
        missingInRepo       = @($Results | Where-Object { $_.status -eq "missingInRepo" }).Count
        missingInWorkspace  = @($Results | Where-Object { $_.status -eq "missingInWorkspace" }).Count
        changed             = @($Results | Where-Object { $_.status -eq "changed" }).Count
        unchanged           = @($Results | Where-Object { $_.status -eq "unchanged" }).Count
    }

    $jsonReport = [PSCustomObject]@{
        pathMode         = $PathMode
        relativePathBase = if ($RelativePathBase) { $RelativePathBase } else { "" }
        stagedPath       = Convert-ToReportPath -Path $StagedPath
        repoParsersPath  = Convert-ToReportPath -Path $RepoParsersPath
        totals           = $totals
        items            = @($Results | Sort-Object functionAlias)
    }

    $markdownReport = ConvertTo-HumanSummary -Items $Results -Totals $totals

    $jsonPath = Join-Path $OutputPath "parser-drift-report.json"
    $mdPath = Join-Path $OutputPath "parser-drift-report.md"

    if ($WhatIf) {
        Write-Message "[WhatIf] Would write machine-readable report: $jsonPath"
        Write-Message "[WhatIf] Would write human-readable report: $mdPath"
        return
    }

    if (-not (Test-Path $OutputPath)) {
        New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
    }

    $jsonReport | ConvertTo-Json -Depth 10 | Set-Content -Path $jsonPath -Encoding UTF8
    Set-Content -Path $mdPath -Value $markdownReport -Encoding UTF8

    Write-Message "Wrote machine-readable drift report: $jsonPath" -Level Success
    Write-Message "Wrote human-readable drift report: $mdPath" -Level Success
}

function Main {
    Write-Message ('=' * 60)
    Write-Message "  Sentinel-As-Code: Parser Drift Report (Phase 3)"
    Write-Message ('=' * 60)

    if ($WhatIf) {
        Write-Message "DRY RUN MODE - report preview only." -Level Warning
    }

    Write-Message "Base Path: $BasePath"
    Write-Message "Staged Path: $StagedPath"
    Write-Message "Repo Parsers Path: $RepoParsersPath"
    Write-Message "Output Path: $OutputPath"
    Write-Message "Path Mode: $PathMode"
    if ($RelativePathBase) {
        Write-Message "Relative Path Base: $RelativePathBase"
    }

    $stagedEntries = Get-ParserEntries -RootPath $StagedPath -SourceName "staged"
    $repoEntries = Get-ParserEntries -RootPath $RepoParsersPath -SourceName "repo"

    Write-Message "Staged parser entries: $(Get-CollectionCount -InputObject $stagedEntries)"
    Write-Message "Repo parser entries: $(Get-CollectionCount -InputObject $repoEntries)"

    $results = Compare-ByAlias -StagedEntries $stagedEntries -RepoEntries $repoEntries
    Write-DriftReports -Results $results

    $changed = @($results | Where-Object { $_.status -eq "changed" }).Count
    $missingInRepo = @($results | Where-Object { $_.status -eq "missingInRepo" }).Count
    $missingInWorkspace = @($results | Where-Object { $_.status -eq "missingInWorkspace" }).Count
    $unchanged = @($results | Where-Object { $_.status -eq "unchanged" }).Count

    Write-Message "Drift classification: missingInRepo=$missingInRepo, missingInWorkspace=$missingInWorkspace, changed=$changed, unchanged=$unchanged" -Level Success
}

try {
    Main
    exit 0
}
catch {
    Write-Host "Parser drift reporting failed: $($_.Exception.Message)" -ForegroundColor Red
    if ($_.InvocationInfo) {
        Write-Host "At: $($_.InvocationInfo.PositionMessage)" -ForegroundColor Red
    }
    if ($_.ScriptStackTrace) {
        Write-Host "Stack: $($_.ScriptStackTrace)" -ForegroundColor Red
    }
    exit 1
}
