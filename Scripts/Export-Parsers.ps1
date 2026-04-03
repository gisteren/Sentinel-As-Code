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
    [switch]$IsGov,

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

            $parsers.Add([PSCustomObject]@{
                id                 = if ($item.name) { [string]$item.name } else { [string]$props.functionAlias }
                name               = if ($propNames -contains "displayName" -and $props.displayName) { [string]$props.displayName } else { [string]$props.functionAlias }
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

function Main {
    Write-PipelineMessage "=" * 60 -Level Info
    Write-PipelineMessage "  Sentinel-As-Code: Parser Export (Phase 1)" -Level Section
    Write-PipelineMessage "=" * 60 -Level Info

    if ($WhatIf) {
        Write-PipelineMessage "DRY RUN MODE — read-only export preview." -Level Warning
    }

    Write-PipelineMessage "Base Path: $BasePath" -Level Info
    Write-PipelineMessage "Output Path: $OutputPath" -Level Info

    Connect-AzureEnvironment
    $parsers = Get-ParserInventory
    Write-InventoryArtifacts -ParserInventory $parsers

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
