<#
.SYNOPSIS
    Exports parser inventory from a Microsoft Sentinel workspace.

.DESCRIPTION
    Phase 1 implementation for parser export. This script authenticates to Azure,
    retrieves workspace saved searches, filters entries that are parser-backed
    (functionAlias present), handles nextLink pagination, and writes a read-only
    inventory output.

    This script does not perform any write operations against Sentinel resources.

.PARAMETER SubscriptionId
    Optional Azure subscription ID. If omitted, current Az context subscription is used.

.PARAMETER ResourceGroup
    Resource group containing the target Log Analytics workspace.

.PARAMETER Workspace
    Log Analytics workspace name.

.PARAMETER BasePath
    Optional repo root path. Defaults to the parent of the Scripts folder.

.PARAMETER OutputPath
    Optional output folder for export artifacts.
    Defaults to '<BasePath>/artifacts/parser-export'.

.PARAMETER IsGov
    Target Azure Government cloud.

.PARAMETER IncludeAllSavedSearches
    When specified, exports complete manifest of all saved searches (not just parsers).
    Output written to separate file: 'saved-searches-inventory.json'.

.PARAMETER WhatIf
    Dry run mode. Retrieves inventory but does not write output files.

.NOTES
    Repository: Sentinel-As-Code
    Phase: Parser Export Plan - Phase 1
    Requires: Az.Accounts
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$SubscriptionId,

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
    [string]$StagingPath,

    [Parameter(Mandatory = $false)]
    [switch]$IsGov,

    [Parameter(Mandatory = $false)]
    [switch]$IncludeAllSavedSearches,

    [Parameter(Mandatory = $false)]
    [switch]$WhatIf
)

#Requires -Modules Az.Accounts

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$InformationPreference = "Continue"

$script:SavedSearchApiVersion = "2025-07-01"
$script:SubscriptionId = $SubscriptionId
$script:ServerUrl = $null
$script:AuthHeader = $null

if (-not $BasePath) {
    $BasePath = Split-Path $PSScriptRoot -Parent
}

if (-not $OutputPath) {
    $OutputPath = Join-Path $BasePath "artifacts/parser-export"
}

if (-not $StagingPath) {
    $StagingPath = Join-Path $OutputPath "staged/Parsers"
}

function Write-PipelineMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Message,

        [Parameter(Mandatory = $false)]
        [ValidateSet("Info", "Warning", "Error", "Section", "Success", "Debug")]
        [string]$Level = "Info"
    )

    $isAdo = $null -ne $env:BUILD_BUILDID

    switch ($Level) {
        "Info"    {
            Write-Host $Message
        }
        "Warning" {
            if ($isAdo) {
                Write-Host "##[warning]$Message"
            }
            else {
                Write-Warning $Message
            }
        }
        "Error"   {
            if ($isAdo) {
                Write-Host "##[error]$Message"
            }
            else {
                Write-Error $Message -ErrorAction Continue
            }
        }
        "Section" {
            if ($isAdo) {
                Write-Host "##[section]$Message"
            }
            else {
                Write-Host "`n$Message" -ForegroundColor Cyan
            }
        }
        "Success" {
            if ($isAdo) {
                Write-Host $Message
            }
            else {
                Write-Host $Message -ForegroundColor Green
            }
        }
        "Debug"   {
            Write-Verbose $Message
        }
    }
}

function Invoke-SentinelApi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,

        [Parameter(Mandatory = $true)]
        [string]$Method,

        [Parameter(Mandatory = $true)]
        [hashtable]$Headers,

        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,

        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 5
    )

    $attempt = 0

    while ($attempt -lt $MaxRetries) {
        $attempt++

        try {
            $response = Invoke-RestMethod -Uri $Uri -Method $Method -Headers $Headers -ContentType "application/json"
            return $response
        }
        catch {
            $statusCode = $null
            if ($_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }

            $retryableCodes = @(429, 500, 502, 503, 504)
            if ($statusCode -and $retryableCodes -contains $statusCode -and $attempt -lt $MaxRetries) {
                $delay = $RetryDelaySeconds * $attempt
                Write-PipelineMessage "API call returned $statusCode. Retrying in ${delay}s (attempt $attempt of $MaxRetries)..." -Level Warning
                Start-Sleep -Seconds $delay
                continue
            }

            $errorDetail = $_.Exception.Message
            if ($_.ErrorDetails.Message) {
                $errorDetail = "HTTP $statusCode - $($_.ErrorDetails.Message)"
            }
            throw "API call failed: $errorDetail"
        }
    }

    throw "API call failed after $MaxRetries attempts: $Method $Uri"
}

function Connect-AzureEnvironment {
    [CmdletBinding()]
    param()

    Write-PipelineMessage "Establishing Azure authentication..." -Level Section

    Update-AzConfig -DisplayBreakingChangeWarning $false -ErrorAction SilentlyContinue -WarningAction SilentlyContinue | Out-Null

    $context = Get-AzContext -WarningAction SilentlyContinue

    if (-not $context) {
        Write-PipelineMessage "No Azure context found. Attempting login..." -Level Info
        if ($IsGov) {
            Connect-AzAccount -Environment AzureUSGovernment -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
        }
        else {
            Connect-AzAccount -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
        }
        $context = Get-AzContext -WarningAction SilentlyContinue
    }

    if (-not $context) {
        throw "AUTH_FAILED: Unable to establish Azure context."
    }

    if ($script:SubscriptionId) {
        Set-AzContext -SubscriptionId $script:SubscriptionId -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
        $context = Get-AzContext -WarningAction SilentlyContinue
    }
    else {
        $script:SubscriptionId = $context.Subscription.Id
    }

    $script:ServerUrl = if ($IsGov) {
        "https://management.usgovcloudapi.net"
    }
    else {
        "https://management.azure.com"
    }

    try {
        $tokenResponse = Get-AzAccessToken -ResourceUrl $script:ServerUrl -ErrorAction Stop -WarningAction SilentlyContinue

        if ($tokenResponse.Token -is [System.Security.SecureString]) {
            $accessToken = $tokenResponse.Token | ConvertFrom-SecureString -AsPlainText
        }
        elseif ($tokenResponse.Token -is [string]) {
            $accessToken = $tokenResponse.Token
        }
        else {
            throw "Unexpected token type: $($tokenResponse.Token.GetType().FullName)"
        }
    }
    catch {
        throw "AUTH_FAILED: Unable to acquire ARM token. $($_.Exception.Message)"
    }

    if (-not $accessToken) {
        throw "AUTH_FAILED: Empty access token returned."
    }

    $script:AuthHeader = @{
        "Content-Type"  = "application/json"
        "Authorization" = "Bearer $accessToken"
    }

    Write-PipelineMessage "Authenticated to subscription: $($context.Subscription.Id) ($($context.Subscription.Name))" -Level Success
    Write-PipelineMessage "Target workspace: $Workspace (Resource Group: $ResourceGroup)" -Level Info
}

function Get-ParserInventory {
    [CmdletBinding()]
    param()

    Write-PipelineMessage "Retrieving workspace saved searches and filtering parser-backed entries..." -Level Section

    $baseUri = "$($script:ServerUrl)/subscriptions/$($script:SubscriptionId)/resourceGroups/$ResourceGroup/providers/Microsoft.OperationalInsights/workspaces/$Workspace/savedSearches?api-version=$($script:SavedSearchApiVersion)"

    $nextUri = $baseUri
    $page = 0
    $savedSearchCount = 0
    $parsers = [System.Collections.Generic.List[object]]::new()

    while ($nextUri) {
        $page++
        Write-PipelineMessage "Fetching page $page" -Level Info

        $response = Invoke-SentinelApi -Uri $nextUri -Method Get -Headers $script:AuthHeader
        $items = @()
        if ($response.PSObject.Properties.Name -contains "value" -and $response.value) {
            $items = @($response.value)
        }

        $savedSearchCount += $items.Count

        foreach ($item in $items) {
            if (-not $item.properties) {
                continue
            }

            $props = $item.properties
            $propNames = @($props.PSObject.Properties.Name)
            if (-not ($propNames -contains "functionAlias") -or [string]::IsNullOrWhiteSpace($props.functionAlias)) {
                continue
            }

            $queryText = if ($propNames -contains "query" -and $props.query) { [string]$props.query } else { "" }
            $queryLength = $queryText.Length
            $descriptionText = if ($propNames -contains "description" -and $props.description) { [string]$props.description } else { "" }

            $parsers.Add([PSCustomObject]@{
                id                 = if ($item.name) { [string]$item.name } else { [string]$props.functionAlias }
                name               = if ($propNames -contains "displayName" -and $props.displayName) { [string]$props.displayName } else { [string]$props.functionAlias }
                description        = $descriptionText
                functionAlias      = [string]$props.functionAlias
                category           = if ($propNames -contains "category" -and $props.category) { [string]$props.category } else { "" }
                functionParameters = if ($propNames -contains "functionParameters" -and $props.functionParameters) { [string]$props.functionParameters } else { "" }
                query              = $queryText
                queryLength        = $queryLength
                resourceId         = if ($item.id) { [string]$item.id } else { "" }
                version            = if ($propNames -contains "version" -and $props.version) { [string]$props.version } else { "" }
            })
        }

        if ($response.PSObject.Properties.Name -contains "nextLink" -and $response.nextLink) {
            $nextUri = [string]$response.nextLink
        }
        else {
            $nextUri = $null
        }
    }

    Write-PipelineMessage "Retrieved $savedSearchCount saved search(es) across $page page(s)." -Level Info
    Write-PipelineMessage "Found $($parsers.Count) parser-backed saved search(es)." -Level Success

    return ,$parsers
}

function Get-AllSavedSearches {
    [CmdletBinding()]
    param()

    Write-PipelineMessage "Retrieving all workspace saved searches..." -Level Section

    $baseUri = "$($script:ServerUrl)/subscriptions/$($script:SubscriptionId)/resourceGroups/$ResourceGroup/providers/Microsoft.OperationalInsights/workspaces/$Workspace/savedSearches?api-version=$($script:SavedSearchApiVersion)"

    $nextUri = $baseUri
    $page = 0
    $savedSearchCount = 0
    $allSavedSearches = [System.Collections.Generic.List[object]]::new()

    while ($nextUri) {
        $page++
        Write-PipelineMessage "Fetching page $page" -Level Info

        $response = Invoke-SentinelApi -Uri $nextUri -Method Get -Headers $script:AuthHeader
        $items = @()
        if ($response.PSObject.Properties.Name -contains "value" -and $response.value) {
            $items = @($response.value)
        }

        $savedSearchCount += $items.Count

        foreach ($item in $items) {
            if (-not $item.properties) {
                continue
            }

            $props = $item.properties
            $propNames = @($props.PSObject.Properties.Name)
            $queryText = if ($propNames -contains "query" -and $props.query) { [string]$props.query } else { "" }
            $queryLength = $queryText.Length
            $isParser = ($propNames -contains "functionAlias") -and (-not [string]::IsNullOrWhiteSpace($props.functionAlias))

            $allSavedSearches.Add([PSCustomObject]@{
                id                 = if ($item.name) { [string]$item.name } else { "" }
                displayName        = if ($propNames -contains "displayName" -and $props.displayName) { [string]$props.displayName } else { "" }
                description        = if ($propNames -contains "description" -and $props.description) { [string]$props.description } else { "" }
                isParser           = $isParser
                functionAlias      = if ($isParser) { [string]$props.functionAlias } else { "" }
                category           = if ($propNames -contains "category" -and $props.category) { [string]$props.category } else { "" }
                query              = $queryText
                queryLength        = $queryLength
                functionParameters = if ($propNames -contains "functionParameters" -and $props.functionParameters) { [string]$props.functionParameters } else { "" }
                resourceId         = if ($item.id) { [string]$item.id } else { "" }
                version            = if ($propNames -contains "version" -and $props.version) { [string]$props.version } else { "" }
            })
        }

        if ($response.PSObject.Properties.Name -contains "nextLink" -and $response.nextLink) {
            $nextUri = [string]$response.nextLink
        }
        else {
            $nextUri = $null
        }
    }

    Write-PipelineMessage "Retrieved $savedSearchCount total saved search(es) across $page page(s)." -Level Success

    return ,$allSavedSearches
}

function Write-AllSavedSearchesInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$AllSavedSearches
    )

    Write-PipelineMessage "Exporting complete saved-searches manifest..." -Level Section

    if ($WhatIf) {
        Write-PipelineMessage "[WhatIf] Would write all saved searches to: $OutputPath/saved-searches-inventory.json" -Level Info
        Write-PipelineMessage "[WhatIf] Total saved searches: $($AllSavedSearches.Count)" -Level Info
        return
    }

    if (-not (Test-Path $OutputPath)) {
        New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
    }

    $savedSearchesPath = Join-Path $OutputPath "saved-searches-inventory.json"
    $AllSavedSearches | ConvertTo-Json -Depth 10 | Set-Content -Path $savedSearchesPath -Encoding UTF8

    Write-PipelineMessage "Wrote complete saved-searches inventory: $savedSearchesPath" -Level Success
}

function Write-InventoryArtifacts {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$ParserInventory
    )

    $summary = [PSCustomObject]@{
        exportedAtUtc  = (Get-Date).ToUniversalTime().ToString("o")
        subscriptionId = $script:SubscriptionId
        resourceGroup  = $ResourceGroup
        workspace      = $Workspace
        parserCount    = $ParserInventory.Count
    }

    if ($WhatIf) {
        Write-PipelineMessage "[WhatIf] Would write inventory artifacts to: $OutputPath" -Level Info
        Write-PipelineMessage "[WhatIf] parser-inventory.json entries: $($ParserInventory.Count)" -Level Info
        return
    }

    if (-not (Test-Path $OutputPath)) {
        New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
    }

    $inventoryPath = Join-Path $OutputPath "parser-inventory.json"
    $summaryPath = Join-Path $OutputPath "parser-summary.json"

    $ParserInventory | ConvertTo-Json -Depth 10 | Set-Content -Path $inventoryPath -Encoding UTF8
    $summary | ConvertTo-Json -Depth 5 | Set-Content -Path $summaryPath -Encoding UTF8

    Write-PipelineMessage "Wrote parser inventory: $inventoryPath" -Level Success
    Write-PipelineMessage "Wrote parser summary: $summaryPath" -Level Success
}

function ConvertTo-NormalizedText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [AllowNull()]
        [string]$Text
    )

    if ($null -eq $Text) {
        return ""
    }

    $normalized = $Text -replace "`r`n", "`n" -replace "`r", "`n"
    $lines = @($normalized.Split("`n", [System.StringSplitOptions]::None))
    $trimmed = foreach ($line in $lines) {
        $line.TrimEnd()
    }

    return ([string]::Join("`n", $trimmed)).Trim("`n")
}

function ConvertTo-YamlSingleQuoted {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    return "'" + ($Value -replace "'", "''") + "'"
}

function ConvertTo-BlockScalar {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [AllowNull()]
        [string]$Value
    )

    $normalized = ConvertTo-NormalizedText -Text $Value
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return @("|")
    }

    $blockLines = @("|")
    foreach ($line in $normalized.Split("`n", [System.StringSplitOptions]::None)) {
        $blockLines += "  $line"
    }

    return $blockLines
}

function ConvertTo-CanonicalParserModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Parser
    )

    $alias = ConvertTo-NormalizedText -Text ([string]$Parser.functionAlias)
    $idValue = $alias
    if ([string]::IsNullOrWhiteSpace($idValue)) {
        $idValue = ConvertTo-NormalizedText -Text ([string]$Parser.id)
    }

    $nameValue = ConvertTo-NormalizedText -Text ([string]$Parser.name)
    if ([string]::IsNullOrWhiteSpace($nameValue)) {
        $nameValue = $idValue
    }

    $descriptionValue = ConvertTo-NormalizedText -Text ([string]$Parser.description)
    if ([string]::IsNullOrWhiteSpace($descriptionValue)) {
        $descriptionValue = "Exported from Microsoft Sentinel workspace function '$alias'."
    }

    $categoryValue = ConvertTo-NormalizedText -Text ([string]$Parser.category)
    if ([string]::IsNullOrWhiteSpace($categoryValue)) {
        $categoryValue = "Uncategorized"
    }

    $queryValue = ConvertTo-NormalizedText -Text ([string]$Parser.query)

    [PSCustomObject]@{
        id             = $idValue
        name           = $nameValue
        description    = $descriptionValue
        category       = $categoryValue
        functionAlias  = $alias
        query          = $queryValue
    }
}

function Test-ParserModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Model
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrWhiteSpace($Model.id)) { $errors.Add("id is required") }
    if ([string]::IsNullOrWhiteSpace($Model.name)) { $errors.Add("name is required") }
    if ([string]::IsNullOrWhiteSpace($Model.category)) { $errors.Add("category is required") }
    if ([string]::IsNullOrWhiteSpace($Model.functionAlias)) { $errors.Add("functionAlias is required") }
    if ([string]::IsNullOrWhiteSpace($Model.query)) { $errors.Add("query is required") }

    return [PSCustomObject]@{
        IsValid = ($errors.Count -eq 0)
        Errors  = @($errors)
    }
}

function ConvertTo-ParserYaml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Model
    )

    $descriptionLines = @((ConvertTo-NormalizedText -Text $Model.description).Split("`n", [System.StringSplitOptions]::None))
    $queryLines = @((ConvertTo-NormalizedText -Text $Model.query).Split("`n", [System.StringSplitOptions]::None))

    if ($descriptionLines.Count -eq 1 -and [string]::IsNullOrWhiteSpace($descriptionLines[0])) {
        $descriptionLines = @("")
    }
    if ($queryLines.Count -eq 1 -and [string]::IsNullOrWhiteSpace($queryLines[0])) {
        $queryLines = @("")
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("id: $(ConvertTo-YamlSingleQuoted -Value $Model.id)")
    $lines.Add("name: $(ConvertTo-YamlSingleQuoted -Value $Model.name)")
    $lines.Add("description: |")
    foreach ($line in $descriptionLines) {
        $lines.Add("  $line")
    }
    $lines.Add("category: $(ConvertTo-YamlSingleQuoted -Value $Model.category)")
    $lines.Add("functionAlias: $(ConvertTo-YamlSingleQuoted -Value $Model.functionAlias)")
    $lines.Add("query: |")
    foreach ($line in $queryLines) {
        $lines.Add("  $line")
    }

    return ([string]::Join("`n", $lines) + "`n")
}

function Get-SafePathSegment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    $clean = $Value.Trim()
    if ([string]::IsNullOrWhiteSpace($clean)) {
        return "Uncategorized"
    }

    return ($clean -replace '[\\/:*?"<>|]', '_')
}

function Write-StagedParserYaml {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$ParserInventory
    )

    Write-PipelineMessage "Normalizing parser inventory and generating staged YAML exports..." -Level Section

    $ordered = @($ParserInventory | Sort-Object -Property @{Expression = { [string]$_.functionAlias } }, @{Expression = { [string]$_.id } })
    $written = 0
    $invalid = 0
    $validationIssues = [System.Collections.Generic.List[string]]::new()
    $usedTargets = @{}

    if ($WhatIf) {
        Write-PipelineMessage "[WhatIf] Would stage parser YAML under: $StagingPath" -Level Info
    }
    elseif (-not (Test-Path $StagingPath)) {
        New-Item -ItemType Directory -Path $StagingPath -Force | Out-Null
    }

    foreach ($parser in $ordered) {
        $model = ConvertTo-CanonicalParserModel -Parser $parser
        $validation = Test-ParserModel -Model $model

        if (-not $validation.IsValid) {
            $invalid++
            $validationIssues.Add("$($model.functionAlias): $($validation.Errors -join '; ')")
            continue
        }

        $categoryPath = Join-Path $StagingPath (Get-SafePathSegment -Value $model.category)
        $baseName = Get-SafePathSegment -Value $model.functionAlias
        $fileName = "$baseName.yaml"
        $targetPath = Join-Path $categoryPath $fileName

        if ($usedTargets.ContainsKey($targetPath)) {
            $idSuffix = Get-SafePathSegment -Value $model.id
            if ([string]::IsNullOrWhiteSpace($idSuffix) -or $idSuffix -eq $baseName) {
                $idSuffix = "$($usedTargets[$targetPath] + 1)"
            }
            $fileName = "$baseName.$idSuffix.yaml"
            $targetPath = Join-Path $categoryPath $fileName
        }
        $usedTargets[$targetPath] = 1

        $yaml = ConvertTo-ParserYaml -Model $model

        if ($WhatIf) {
            Write-PipelineMessage "[WhatIf] Would write staged parser: $targetPath" -Level Info
        }
        else {
            if (-not (Test-Path $categoryPath)) {
                New-Item -ItemType Directory -Path $categoryPath -Force | Out-Null
            }
            Set-Content -Path $targetPath -Value $yaml -Encoding UTF8
            $written++
        }
    }

    $phase2Summary = [PSCustomObject]@{
        exportedAtUtc       = (Get-Date).ToUniversalTime().ToString("o")
        workspace           = $Workspace
        resourceGroup       = $ResourceGroup
        parserInputCount    = $ParserInventory.Count
        stagedWriteCount    = if ($WhatIf) { $ParserInventory.Count - $invalid } else { $written }
        invalidCount        = $invalid
        stagingPath         = $StagingPath
        validationIssues    = @($validationIssues)
        mode                = if ($WhatIf) { "WhatIf" } else { "Write" }
    }

    if ($WhatIf) {
        Write-PipelineMessage "[WhatIf] Staging summary: valid=$($phase2Summary.stagedWriteCount), invalid=$invalid" -Level Info
        return
    }

    $summaryPath = Join-Path $OutputPath "parser-phase2-summary.json"
    $phase2Summary | ConvertTo-Json -Depth 5 | Set-Content -Path $summaryPath -Encoding UTF8

    if ($invalid -gt 0) {
        Write-PipelineMessage "Phase 2 generated with $invalid invalid parser model(s). See parser-phase2-summary.json." -Level Warning
    }
    Write-PipelineMessage "Staged parser YAML exports written: $written" -Level Success
    Write-PipelineMessage "Wrote Phase 2 summary: $summaryPath" -Level Success
}

function Main {
    Write-PipelineMessage ('=' * 60) -Level Info
    Write-PipelineMessage "  Sentinel-As-Code: Parser Export (Phase 1)" -Level Section
    Write-PipelineMessage ('=' * 60) -Level Info

    if ($WhatIf) {
        Write-PipelineMessage "DRY RUN MODE — read-only export preview." -Level Warning
    }

    Write-PipelineMessage "Base Path: $BasePath" -Level Info
    Write-PipelineMessage "Output Path: $OutputPath" -Level Info
    Write-PipelineMessage "Staging Path: $StagingPath" -Level Info

    Connect-AzureEnvironment
    $parsers = Get-ParserInventory
    Write-InventoryArtifacts -ParserInventory $parsers
    Write-StagedParserYaml -ParserInventory $parsers

    if ($IncludeAllSavedSearches) {
        $allSavedSearches = Get-AllSavedSearches
        Write-AllSavedSearchesInventory -AllSavedSearches $allSavedSearches
    }

    Write-PipelineMessage "Phase 1 parser export completed successfully." -Level Success
}

try {
    Main
    exit 0
}
catch {
    $msg = $_.Exception.Message
    Write-PipelineMessage "Parser export failed: $msg" -Level Error

    if ($msg -like "AUTH_FAILED:*") {
        exit 10
    }

    exit 1
}
