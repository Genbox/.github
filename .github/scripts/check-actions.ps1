# Requires yq v4 and PowerShell 7.4 or later.
param(
    [string] $Path = '.github/actions',
    [string] $WorkflowPath = '.github/workflows'
)

$ErrorActionPreference = 'Stop'

# GitHub substitutes expressions before the shell runs, so syntax checks see placeholders.
function Remove-Expression([string] $Body) {
    $Body -replace '\$\{\{.*?\}\}', 'EXPRESSION'
}

function Test-PowerShell([string] $File, [string] $Body) {
    try {
        [scriptblock]::Create((Remove-Expression $Body)) | Out-Null
    }
    catch {
        throw "Invalid PowerShell syntax in ${File}: $($_.Exception.Message)"
    }
}

function Test-Pin([string] $File, [string] $Uses) {
    if ($Uses -like './*') {
        return
    }
    if ($Uses -like 'docker://*') {
        if ($Uses -cnotmatch '@sha256:[0-9a-f]{64}$') {
            throw "$File uses '$Uses' without a SHA-256 image digest."
        }
    }
    elseif ($Uses -notmatch '@[0-9a-f]{40}$') {
        throw "$File uses '$Uses' without a full commit SHA."
    }
}

foreach ($name in 'setup-dotnet', 'publish-nuget') {
    $directory = Join-Path $Path $name
    if (!(Test-Path -LiteralPath "$directory/action.yml" -PathType Leaf) -and
        !(Test-Path -LiteralPath "$directory/action.yaml" -PathType Leaf)) {
        throw "Missing public action at $directory."
    }
}

$schemaUrl = 'https://raw.githubusercontent.com/SchemaStore/schemastore/d189335c3a3a14864f8ad076b685a597765c8ddf/src/schemas/json/github-action.json'
$schema = (Invoke-WebRequest -Uri $schemaUrl).Content
$files = @(Get-ChildItem -LiteralPath $Path -Recurse -File | Where-Object Name -cin 'action.yml', 'action.yaml')
foreach ($item in $files) {
    $file = $item.FullName
    Write-Output "Checking $file"
    $json = yq -o=json -I=0 '.' $file
    if ($LASTEXITCODE -ne 0 -or $json -isnot [string] -or !(Test-Json -Json $json -Schema $schema)) {
        throw "$file must contain one valid GitHub action."
    }

    $runs = (ConvertFrom-Json -InputObject $json -AsHashtable).runs
    if ($runs.using -cne 'composite' -or !$runs.steps.Count) {
        throw "$file must be a composite action with at least one step."
    }

    foreach ($step in $runs.steps) {
        if ($step.Contains('uses')) {
            Test-Pin $file $step.uses
            continue
        }

        switch ($step.shell) {
            'pwsh' {
                Test-PowerShell $file $step.run
            }
            'bash' {
                Remove-Expression $step.run | bash -n
                if ($LASTEXITCODE -ne 0) {
                    throw "Invalid Bash syntax in $file."
                }
            }
            default {
                throw "Unsupported shell '$($step.shell)' in $file. Use pwsh or bash."
            }
        }
    }
}
Write-Output "Checked $($files.Count) actions."

# actionlint runs ShellCheck on Bash steps but checks no PowerShell, so parse the pwsh steps of the workflows here.
$workflows = @(Get-ChildItem -LiteralPath $WorkflowPath -File | Where-Object Extension -cin '.yml', '.yaml')
foreach ($item in $workflows) {
    $file = $item.FullName
    Write-Output "Checking $file"
    $json = yq -o=json -I=0 '.' $file
    if ($LASTEXITCODE -ne 0 -or $json -isnot [string]) {
        throw "$file must contain one YAML document."
    }

    $workflow = ConvertFrom-Json -InputObject $json -AsHashtable
    foreach ($job in $workflow.jobs.Values) {
        # Callers require SHA pinning, which rejects a branch or tag anywhere in a reusable workflow.
        if ($job.Contains('uses')) {
            Test-Pin $file $job.uses
        }
        $defaultShell = $job.defaults.run.shell ?? $workflow.defaults.run.shell
        foreach ($step in $job.steps) {
            if ($step.Contains('uses')) {
                Test-Pin $file $step.uses
            }
            if ($step.Contains('run') -and ($step.shell ?? $defaultShell) -ceq 'pwsh') {
                Test-PowerShell $file $step.run
            }
        }
    }
}
Write-Output "Checked the pins and PowerShell steps of $($workflows.Count) workflows."
