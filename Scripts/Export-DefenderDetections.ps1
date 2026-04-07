<#
.SYNOPSIS
    Exports existing custom detection rules from Microsoft Defender XDR to YAML files.

.DESCRIPTION
    This script connects to Microsoft Graph Security API (beta), reads custom detection
    rules from Defender XDR, and exports each rule as a YAML file compatible with the
    DefenderCustomDetections folder structure used by this repository.

    Exported files can be reviewed, version controlled, and redeployed with the
    Deploy-DefenderDetections.ps1 script.

.PARAMETER BasePath
    The root path of the repository containing the DefenderCustomDetections folder.
    Defaults to the parent directory of this Scripts folder.

.PARAMETER OutputPath
    Optional explicit output path for exported YAML files.
    Defaults to <BasePath>\DefenderCustomDetections.

.PARAMETER IsGov
    When specified, targets Azure Government cloud endpoints.

.PARAMETER CleanOutput
    When specified, removes existing exported YAML files in the output folder before export.

.PARAMETER Flatten
    When specified, exports all rules directly into OutputPath (no category subfolders).

.NOTES
    Author:         noodlemctwoodle
    Version:        1.0.0
    Last Updated:   2026-04-07
    Repository:     Sentinel-As-Code
    API:            Microsoft Graph Security API (beta)
    Requires:       Az.Accounts, powershell-yaml
    Permissions:    CustomDetection.Read.All (or CustomDetection.ReadWrite.All)

.EXAMPLE
    .\Export-DefenderDetections.ps1

    Exports rules to .\DefenderCustomDetections using category subfolders.

.EXAMPLE
    .\Export-DefenderDetections.ps1 -CleanOutput

    Clears existing YAML files in output folder before exporting.

.EXAMPLE
    .\Export-DefenderDetections.ps1 -OutputPath "C:\temp\defender-export" -Flatten

    Exports all rules into a single flat folder.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$BasePath
    ,
    [Parameter(Mandatory = $false)]
    [string]$OutputPath
    ,
    [Parameter(Mandatory = $false)]
    [switch]$IsGov
    ,
    [Parameter(Mandatory = $false)]
    [switch]$CleanOutput
    ,
    [Parameter(Mandatory = $false)]
    [switch]$Flatten
)

#Requires -Modules Az.Accounts

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$InformationPreference = "Continue"

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
$script:GraphBaseUrl = if ($IsGov) {
    "https://graph.microsoft.us"
} else {
    "https://graph.microsoft.com"
}

$script:GraphApiVersion = "beta"
$script:DetectionRulesEndpoint = "$($script:GraphBaseUrl)/$($script:GraphApiVersion)/security/rules/detectionRules"

# ---------------------------------------------------------------------------
# Resolve paths
# ---------------------------------------------------------------------------
if (-not $BasePath) {
    $BasePath = Split-Path $PSScriptRoot -Parent
}

if (-not $OutputPath) {
    $OutputPath = Join-Path $BasePath "DefenderCustomDetections"
}

# ---------------------------------------------------------------------------
# Helper: Write ADO pipeline commands where applicable, otherwise standard output
# ---------------------------------------------------------------------------
function Write-PipelineMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Message
        ,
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

# ---------------------------------------------------------------------------
# Helper: Invoke Graph API with retry logic
# ---------------------------------------------------------------------------
function Invoke-GraphApi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri
        ,
        [Parameter(Mandatory = $true)]
        [string]$Method
        ,
        [Parameter(Mandatory = $true)]
        [hashtable]$Headers
        ,
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3
        ,
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 5
    )

    $attempt = 0

    while ($attempt -lt $MaxRetries) {
        $attempt++

        try {
            $response = Invoke-RestMethod -Uri $Uri -Method $Method -Headers $Headers
            return $response
        }
        catch {
            $statusCode = $null
            if ($_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }

            $retryableCodes = @(429, 500, 502, 503, 504)

            if ($statusCode -eq 429 -and $attempt -lt $MaxRetries) {
                $retryAfter = $RetryDelaySeconds * $attempt
                try {
                    $retryAfterHeader = $_.Exception.Response.Headers.GetValues("Retry-After") | Select-Object -First 1
                    if ($retryAfterHeader) {
                        $retryAfter = [int]$retryAfterHeader
                    }
                }
                catch {}
                Write-PipelineMessage "Graph API throttled (429). Retrying in ${retryAfter}s (attempt $attempt of $MaxRetries)..." -Level Warning
                Start-Sleep -Seconds $retryAfter
                continue
            }

            if ($statusCode -and $retryableCodes -contains $statusCode -and $attempt -lt $MaxRetries) {
                $delay = $RetryDelaySeconds * $attempt
                Write-PipelineMessage "Graph API returned $statusCode. Retrying in ${delay}s (attempt $attempt of $MaxRetries)..." -Level Warning
                Start-Sleep -Seconds $delay
                continue
            }

            $errorDetail = $_.Exception.Message
            if ($_.ErrorDetails.Message) {
                $errorDetail = "HTTP $statusCode - $($_.ErrorDetails.Message)"
            }

            throw "Graph API call failed: $errorDetail"
        }
    }
}

# ---------------------------------------------------------------------------
# Authentication: Acquire Microsoft Graph token
# ---------------------------------------------------------------------------
function Connect-GraphEnvironment {
    [CmdletBinding()]
    param()

    Write-PipelineMessage "Establishing Microsoft Graph authentication..." -Level Section

    # Suppress Az module version upgrade warnings
    Update-AzConfig -DisplayBreakingChangeWarning $false -ErrorAction SilentlyContinue | Out-Null

    $context = Get-AzContext

    if (-not $context) {
        Write-PipelineMessage "No Azure context found. Attempting login..." -Level Info
        if ($IsGov) {
            Connect-AzAccount -Environment AzureUSGovernment -ErrorAction Stop | Out-Null
        }
        else {
            Connect-AzAccount -ErrorAction Stop | Out-Null
        }
        $context = Get-AzContext
    }

    if (-not $context) {
        throw "Failed to establish Azure context. Ensure you are authenticated."
    }

    Write-PipelineMessage "Authenticated as: $($context.Account.Id) (Tenant: $($context.Tenant.Id))" -Level Success

    $graphResource = $script:GraphBaseUrl
    try {
        $tokenResponse = Get-AzAccessToken -ResourceUrl $graphResource -ErrorAction Stop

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
        throw "Failed to acquire Microsoft Graph token. Ensure the Service Principal has 'CustomDetection.Read.All' or 'CustomDetection.ReadWrite.All' Graph application permission with admin consent. Error: $($_.Exception.Message)"
    }

    if (-not $accessToken) {
        throw "Failed to acquire a Graph access token."
    }

    $script:GraphAuthHeader = @{
        'Authorization' = "Bearer $accessToken"
    }

    Write-PipelineMessage "Graph API endpoint: $($script:DetectionRulesEndpoint)" -Level Info
    if ($IsGov) {
        Write-PipelineMessage "Azure Government cloud mode enabled (graph.microsoft.us)." -Level Info
    }
}

# ---------------------------------------------------------------------------
# Get existing detection rules
# ---------------------------------------------------------------------------
function Get-DetectionRules {
    [CmdletBinding()]
    param()

    Write-PipelineMessage "Fetching custom detection rules from Defender XDR..." -Level Section

    $allRules = @()
    $uri = $script:DetectionRulesEndpoint

    while ($uri) {
        $response = Invoke-GraphApi -Uri $uri -Method Get -Headers $script:GraphAuthHeader
        if ($response.value) {
            $allRules += $response.value
        }
        $uri = if ($response.PSObject.Properties['@odata.nextLink']) { $response.'@odata.nextLink' } else { $null }
    }

    Write-PipelineMessage "Retrieved $($allRules.Count) rule(s)." -Level Success
    return $allRules
}

# ---------------------------------------------------------------------------
# Build export-friendly file names and folder categories
# ---------------------------------------------------------------------------
function ConvertTo-SafeFileName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $false)]
        [string]$Fallback = "DetectionRule"
    )

    $safe = $Name -replace '[^a-zA-Z0-9\-_ ]', ''
    $safe = $safe.Trim() -replace '\s+', ''

    if ([string]::IsNullOrWhiteSpace($safe)) {
        $safe = $Fallback
    }

    return $safe
}

function Get-RuleCategory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Rule
    )

    # Prefer impacted asset type when present.
    $impactedAssets = $Rule.detectionAction.alertTemplate.impactedAssets
    if ($impactedAssets) {
        $assetTypes = @($impactedAssets | ForEach-Object { $_.'@odata.type' })
        if ($assetTypes -match 'impactedDeviceAsset') { return 'Endpoint' }
        if ($assetTypes -match 'impactedMailboxAsset') { return 'Email' }
        if ($assetTypes -match 'impactedUserAsset') { return 'Identity' }
    }

    # Fall back to query table hints.
    $queryText = [string]$Rule.queryCondition.queryText
    if ($queryText -match 'Device|ProcessEvents|DeviceProcessEvents') { return 'Endpoint' }
    if ($queryText -match 'Email|Mail|EmailEvents|UrlClickEvents') { return 'Email' }
    if ($queryText -match 'Identity|Aad|Entra|Signin|Logon') { return 'Identity' }

    return 'General'
}

# ---------------------------------------------------------------------------
# Convert Graph rule shape to repository YAML shape
# ---------------------------------------------------------------------------
function ConvertTo-DetectionYamlObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [psobject]$Rule
    )

    $alertTemplate = @{
        title    = $Rule.detectionAction.alertTemplate.title
        severity = [string]$Rule.detectionAction.alertTemplate.severity
        category = [string]$Rule.detectionAction.alertTemplate.category
    }

    if ($Rule.detectionAction.alertTemplate.description) {
        $alertTemplate.description = $Rule.detectionAction.alertTemplate.description
    }
    if ($Rule.detectionAction.alertTemplate.mitreTechniques) {
        $alertTemplate.mitreTechniques = @($Rule.detectionAction.alertTemplate.mitreTechniques)
    }
    if ($Rule.detectionAction.alertTemplate.recommendedActions) {
        $alertTemplate.recommendedActions = $Rule.detectionAction.alertTemplate.recommendedActions
    }
    if ($Rule.detectionAction.alertTemplate.impactedAssets) {
        $alertTemplate.impactedAssets = @($Rule.detectionAction.alertTemplate.impactedAssets)
    }

    $detectionAction = @{
        alertTemplate = $alertTemplate
    }

    if ($Rule.detectionAction.responseActions) {
        $detectionAction.responseActions = @($Rule.detectionAction.responseActions)
    }

    $queryCondition = @{
        queryText = $Rule.queryCondition.queryText
    }

    if ($Rule.queryCondition.lastModifiedDateTime) {
        $queryCondition.lastModifiedDateTime = $Rule.queryCondition.lastModifiedDateTime
    }

    return [ordered]@{
        displayName     = $Rule.displayName
        isEnabled       = [bool]$Rule.isEnabled
        queryCondition  = $queryCondition
        schedule        = @{ period = [string]$Rule.schedule.period }
        detectionAction = $detectionAction
    }
}

# ---------------------------------------------------------------------------
# Export logic
# ---------------------------------------------------------------------------
function Export-DetectionRules {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [array]$Rules
    )

    if (-not (Get-Module -ListAvailable -Name powershell-yaml)) {
        Write-PipelineMessage "Installing powershell-yaml module..." -Level Info
        Install-Module -Name powershell-yaml -Force -Scope CurrentUser
    }
    Import-Module powershell-yaml -ErrorAction Stop

    if (-not (Test-Path $OutputPath)) {
        New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
    }

    if ($CleanOutput) {
        Write-PipelineMessage "Cleaning existing YAML files under '$OutputPath'..." -Level Warning
        Get-ChildItem -Path $OutputPath -Include '*.yaml', '*.yml' -Recurse -File | Remove-Item -Force
    }

    $writtenPaths = @{}
    $exported = 0
    $skipped = 0

    foreach ($rule in $Rules) {
        if ([string]::IsNullOrWhiteSpace([string]$rule.displayName)) {
            Write-PipelineMessage "Skipping unnamed rule (ID: $($rule.id))." -Level Warning
            $skipped++
            continue
        }

        $category = if ($Flatten) { '' } else { Get-RuleCategory -Rule $rule }
        $targetFolder = if ([string]::IsNullOrWhiteSpace($category)) {
            $OutputPath
        }
        else {
            Join-Path $OutputPath $category
        }

        if (-not (Test-Path $targetFolder)) {
            New-Item -Path $targetFolder -ItemType Directory -Force | Out-Null
        }

        $baseName = ConvertTo-SafeFileName -Name ([string]$rule.displayName) -Fallback ([string]$rule.id)
        $fileName = "$baseName.yaml"
        $filePath = Join-Path $targetFolder $fileName

        if ($writtenPaths.ContainsKey($filePath) -or (Test-Path $filePath)) {
            $shortId = [string]$rule.id
            if ($shortId.Length -gt 8) {
                $shortId = $shortId.Substring(0, 8)
            }
            $fileName = "${baseName}_$shortId.yaml"
            $filePath = Join-Path $targetFolder $fileName
        }

        $exportObject = ConvertTo-DetectionYamlObject -Rule $rule
        $yaml = ConvertTo-Yaml -Data $exportObject
        $yaml = ($yaml -replace "\r?\n", "`n").TrimEnd() + "`n"

        Set-Content -Path $filePath -Value $yaml -Encoding UTF8
        $writtenPaths[$filePath] = $true
        $exported++

        Write-PipelineMessage "Exported: $($rule.displayName) -> $filePath" -Level Info
    }

    return @{
        Exported = $exported
        Skipped  = $skipped
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
function Main {
    $scriptStartTime = Get-Date

    Write-PipelineMessage ("=" * 60) -Level Info
    Write-PipelineMessage "  Sentinel-As-Code: Export Defender Custom Detections" -Level Section
    Write-PipelineMessage ("=" * 60) -Level Info

    Write-PipelineMessage "Configuration:" -Level Info
    Write-PipelineMessage "  Base Path:   $BasePath" -Level Info
    Write-PipelineMessage "  Output Path: $OutputPath" -Level Info
    Write-PipelineMessage "  Graph URL:   $($script:GraphBaseUrl)" -Level Info
    Write-PipelineMessage "  Endpoint:    $($script:DetectionRulesEndpoint)" -Level Info
    Write-PipelineMessage "  Flatten:     $Flatten" -Level Info
    Write-PipelineMessage "  CleanOutput: $CleanOutput" -Level Info

    Connect-GraphEnvironment
    $rules = Get-DetectionRules

    if ($rules.Count -eq 0) {
        Write-PipelineMessage "No custom detection rules found. Nothing to export." -Level Warning
        return
    }

    $result = Export-DetectionRules -Rules $rules

    $duration = (Get-Date) - $scriptStartTime
    Write-PipelineMessage "Export summary: exported=$($result.Exported), skipped=$($result.Skipped), duration=$($duration.ToString('hh\:mm\:ss'))" -Level Success
}

Main
