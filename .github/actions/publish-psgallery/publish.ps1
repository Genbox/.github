#Requires -Modules @{ ModuleName = 'Microsoft.PowerShell.PSResourceGet'; ModuleVersion = '1.1.0' }
# The action always passes -Repository PSGallery. Other repositories are for local rehearsals only. -Repository has no
# default, so a local run never reaches the PowerShell Gallery by accident.
param(
    [Parameter(Mandatory)]
    [string] $Repository
)

$ErrorActionPreference = 'Stop'

function Read-Nuspec([string] $File) {
    $stream = $null
    $archive = [System.IO.Compression.ZipFile]::OpenRead($File)
    try {
        $entries = @($archive.Entries | Where-Object { $_.FullName -notmatch '/' -and $_.Name -like '*.nuspec' })
        if ($entries.Count -ne 1) {
            throw "$File must hold exactly one nuspec at its root."
        }
        $stream = $entries[0].Open()
        $nuspec = [xml]::new()
        $nuspec.Load($stream)
        $nuspec.package.metadata
    }
    finally {
        ${stream}?.Dispose()
        $archive.Dispose()
    }
}

function Test-VersionConflict([Exception] $Exception) {
    for ($cause = $Exception; $cause; $cause = $cause.InnerException) {
        if ($cause -is [Net.Http.HttpRequestException] -and $null -ne $cause.StatusCode) {
            return $cause.StatusCode -eq [Net.HttpStatusCode]::Conflict
        }
        if ($cause -is [Microsoft.PowerShell.Commands.HttpResponseException]) {
            return $cause.Response.StatusCode -eq [Net.HttpStatusCode]::Conflict
        }
    }

    # PSResourceGet can flatten the HTTP response into a message.
    return $Exception.Message -match '(?:^|Response status code does not indicate success:\s*)409\s+\((?:Conflict\b|[^()]*\balready (?:exists|contains)\b)[^()]*\)\.?$'
}

function Write-Summary([string] $Line) {
    Write-Output $Line
    if ($env:GITHUB_STEP_SUMMARY) {
        $Line | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY
    }
}

if (!$env:PSGALLERY_API_KEY) {
    throw 'The api-key input is empty. Pass the PowerShell Gallery key from the environment secret.'
}
if (!$env:MODULE_ID) {
    throw 'The module input is empty.'
}

$path = 'artifacts/ci/powershell/packages'
$packages = @(Get-ChildItem -LiteralPath $path -Filter *.nupkg -File)
if ($packages.Count -ne 1) {
    throw "$path must hold exactly one module package, but holds $($packages.Count)."
}
$file = $packages[0].FullName
$metadata = Read-Nuspec $file
$id = $metadata.id
$version = $metadata.version

if ($id -cne $env:MODULE_ID) {
    throw "$($packages[0].Name) has the id '$id', but the module input is '$env:MODULE_ID'."
}
if ($version -like '*-*') {
    throw "$id $version is a prerelease. The PowerShell Gallery receives stable versions only."
}
if ($version -cne $env:GITHUB_REF_NAME) {
    throw "$id $version does not match the tag '$env:GITHUB_REF_NAME'."
}

# A version on the Gallery cannot be replaced or deleted, so a rerun skips it instead of failing.
$existing = Find-PSResource -Name $id -Version $version -Repository $Repository -ErrorAction SilentlyContinue
if (!$existing) {
    try {
        Publish-PSResource -NupkgPath $file -Repository $Repository -ApiKey $env:PSGALLERY_API_KEY -SkipDependenciesCheck
    }
    catch {
        # The search index can lag behind a publish. Only a confirmed version conflict counts as a duplicate.
        if (!(Test-VersionConflict $_.Exception)) { throw }
        $existing = $true
    }
}

if ($existing) {
    Write-Output "::notice::$id $version is already on $Repository."
    Write-Summary "Skipped $id $version, which is already on $Repository."
}
else {
    Write-Summary "Published $id $version to $Repository."
}
