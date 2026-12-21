#Requires -Modules @{ ModuleName = 'Microsoft.PowerShell.PSResourceGet'; ModuleVersion = '1.1.0' }
# Rehearses the publish-psgallery action against a temporary folder repository. It never contacts the PowerShell Gallery.
$ErrorActionPreference = 'Stop'
$publish = Join-Path $PSScriptRoot '../actions/publish-psgallery/publish.ps1'
$root = Join-Path ($env:RUNNER_TEMP ?? [System.IO.Path]::GetTempPath()) "psgallery-rehearsal-$([guid]::NewGuid().ToString('N'))"
$repository = "Rehearsal$([guid]::NewGuid().ToString('N'))"

function New-ModulePackage([string] $Name, [string] $Version, [string] $Prerelease) {
    $module = Join-Path $root "modules/$Name-$Version$Prerelease/$Name"
    $workspace = Join-Path $root "$Name-$Version$Prerelease"
    $destination = Join-Path $workspace 'artifacts/ci/powershell/packages'
    New-Item -ItemType Directory -Path $module, $destination | Out-Null
    'function Get-Rehearsal { 42 }' | Set-Content -LiteralPath "$module/$Name.psm1"
    $manifest = @{
        Path = "$module/$Name.psd1"
        RootModule = "$Name.psm1"
        ModuleVersion = $Version
        Author = 'Rehearsal'
        Description = 'Rehearsal module for the publish-psgallery action.'
        FunctionsToExport = 'Get-Rehearsal'
        CmdletsToExport = @()
        VariablesToExport = @()
        AliasesToExport = @()
    }
    if ($Prerelease) {
        $manifest.Prerelease = $Prerelease
    }
    New-ModuleManifest @manifest
    Compress-PSResource -Path $module -DestinationPath $destination
    $workspace
}

# Runs the action script as the action does, and returns its output, or the error message when it fails.
function Invoke-Publish([string] $Workspace, [string] $Module, [string] $Tag, [string] $ApiKey = 'rehearsal-key') {
    Push-Location -LiteralPath $Workspace
    $previous = $env:PSGALLERY_API_KEY, $env:MODULE_ID, $env:GITHUB_REF_NAME
    $env:MODULE_ID = $Module
    $env:GITHUB_REF_NAME = $Tag
    $env:PSGALLERY_API_KEY = $ApiKey
    try {
        [pscustomobject] @{ Failed = $false; Text = (& $publish -Repository $repository | Out-String) }
    }
    catch {
        [pscustomobject] @{ Failed = $true; Text = $_.Exception.Message }
    }
    finally {
        $env:PSGALLERY_API_KEY, $env:MODULE_ID, $env:GITHUB_REF_NAME = $previous
        Pop-Location
    }
}

# Runs the action script with a Gallery that misses the version in its search index and fails the push with $Failure.
function Invoke-FailedPush([string] $Workspace, $Failure) {
    function Find-PSResource {
    }
    function Publish-PSResource {
        throw $Failure
    }
    Invoke-Publish $Workspace 'Rehearsal.Module' '1.0.0'
}

function Assert-Result([string] $Case, $Result, [bool] $Failed, [string] $Pattern) {
    if ($Result.Failed -ne $Failed -or $Result.Text -notmatch $Pattern) {
        throw "${Case}: expected $(if ($Failed) { 'a failure' } else { 'success' }) matching '$Pattern', but got: $($Result.Text)"
    }
    Write-Output "${Case}: ok"
}

try {
    $feed = Join-Path $root 'feed'
    New-Item -ItemType Directory -Path $feed | Out-Null
    Register-PSResourceRepository -Name $repository -Uri $feed -Trusted

    $stable = New-ModulePackage 'Rehearsal.Module' '1.0.0'
    $prerelease = New-ModulePackage 'Rehearsal.Module' '1.0.1' 'alpha1'

    Assert-Result 'Missing key' (Invoke-Publish $stable 'Rehearsal.Module' '1.0.0' '') $true 'api-key input is empty'
    Assert-Result 'Wrong id' (Invoke-Publish $stable 'Other.Module' '1.0.0') $true "has the id 'Rehearsal.Module'"
    Assert-Result 'Prerelease' (Invoke-Publish $prerelease 'Rehearsal.Module' '1.0.1-alpha1') $true 'is a prerelease'
    Assert-Result 'Tag mismatch' (Invoke-Publish $stable 'Rehearsal.Module' '1.0.2') $true "does not match the tag '1.0.2'"
    if (Get-ChildItem -LiteralPath $feed -File) {
        throw 'A failed case published to the repository.'
    }

    Assert-Result 'First publish from Builder output' (Invoke-Publish $stable 'Rehearsal.Module' '1.0.0') $false 'Published Rehearsal.Module 1.0.0'
    $duplicate = Invoke-Publish $stable 'Rehearsal.Module' '1.0.0'
    Assert-Result 'Second publish' $duplicate $false 'Skipped Rehearsal.Module 1.0.0'
    $published = @(Get-ChildItem -LiteralPath $feed -File -Filter *.nupkg)
    if ($published.Count -ne 1 -or $published[0].Name -cne 'Rehearsal.Module.1.0.0.nupkg') {
        throw "The repository holds $($published.Name -join ', ') instead of Rehearsal.Module.1.0.0.nupkg."
    }

    $conflict = "Response status code does not indicate success: 409 (A package with id 'Rehearsal.Module' and version '1.0.0' already exists and cannot be modified.)."
    $delayed = Invoke-FailedPush $stable $conflict
    if ($delayed.Failed -or $delayed.Text -cne $duplicate.Text) {
        throw 'A delayed Gallery index should give the same notice and summary as a known duplicate.'
    }
    $cases = @(
        @('Unrelated request number', '502 Bad Gateway. Conflict resolving request 409.', $true, 'Bad Gateway'),
        @('Structured conflict', [Net.Http.HttpRequestException]::new('Rejected', $null, 409), $false, 'Skipped Rehearsal.Module 1.0.0'),
        @('Status takes precedence', [Net.Http.HttpRequestException]::new('409 (Conflict)', $null, 502), $true, 'Conflict'),
        @('Feed conflict on push', "409 (Conflict - The feed already contains 'Rehearsal.Module 1.0.0'.)", $false, 'Skipped Rehearsal.Module 1.0.0'),
        @('Other 409 text', '502 (Bad Gateway) from the proxy, error 409, request 409a1, 4096 bytes.', $true, 'Bad Gateway'),
        @('Other conflict', 'Conflict between the module manifest and the package.', $true, 'Conflict between'),
        @('Bare conflict on push', 'Response status code does not indicate success: 409 (Conflict).', $false, 'Skipped Rehearsal.Module 1.0.0'),
        @('Other failure', 'Response status code does not indicate success: 500 (Internal Server Error).', $true, 'Internal Server Error')
    )
    foreach ($case in $cases) {
        $name, $message, $failed, $pattern = $case
        Assert-Result $name (Invoke-FailedPush $stable $message) $failed $pattern
    }
}
finally {
    Unregister-PSResourceRepository -Name $repository -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output 'The publish-psgallery rehearsal passed.'