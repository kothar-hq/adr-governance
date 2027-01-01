<#
.SYNOPSIS
The composite action's entry point: works out what to compare from the GitHub event, and runs Test-Adr.ps1.
.DESCRIPTION
Runs in the checked-out repository. The ADRs are validated only when docs/adr or the calling workflow's own file
changed, because nothing else can change the result: every setting is in that file, next to the action's pinned
version. Otherwise it says so and exits 0, so the check can be a required one.

A pull request is compared with its base branch, a push with the commit before it, and a merge queue entry with its
base. A run by hand or on a schedule always validates.

Everything comes from environment variables: GitHub's own, and ADR_FORMAT, ADR_CATEGORIES, ADR_IGNORED_FOLDERS and
ADR_MAIN_BRANCH from action.yml.
.EXAMPLE
./scripts/Invoke-AdrAction.ps1
#>
#Requires -Version 7.4
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$main = $env:ADR_MAIN_BRANCH ? $env:ADR_MAIN_BRANCH : 'main'
$parameters = @{
    RepositoryRoot = (Get-Location).ProviderPath
    Format         = $env:ADR_FORMAT
    IgnoreFolder   = [string]$env:ADR_IGNORED_FOLDERS
    MainBranch     = $main
    TargetBranch   = [string]$env:GITHUB_REF_NAME
}
if ("$env:ADR_CATEGORIES".Trim()) { $parameters.Category = $env:ADR_CATEGORIES }

$payload = $null
if ($env:GITHUB_EVENT_PATH) { $payload = Get-Content -Raw -LiteralPath $env:GITHUB_EVENT_PATH | ConvertFrom-Json -AsHashtable }
$base = ''
switch ($env:GITHUB_EVENT_NAME) {
    'pull_request' {
        $base = "origin/$env:GITHUB_BASE_REF"
        $parameters.TargetBranch = $env:GITHUB_BASE_REF
    }
    'merge_group' {
        $base = $payload.merge_group.base_sha
        $parameters.TargetBranch = $payload.merge_group.base_ref -replace '^refs/heads/'
    }
    'push' {
        $base = $payload.before
        git cat-file -e "$base^{commit}" 2>$null
        # All zeros for a new branch, or a commit that a force push removed
        if ($LASTEXITCODE) {
            Write-Output "::warning::The commit before this push isn't available, so changes to accepted ADRs are compared with $main only"
            $base = ''
        }
    }
    { $_ -in 'workflow_dispatch', 'schedule' } { }
    default { throw "The ADR check doesn't support the event '$env:GITHUB_EVENT_NAME'" }
}

if ($base) {
    $mergeBase = git merge-base $base HEAD
    if ($LASTEXITCODE) { throw "Can't compare with '$base'. Check out the full history (fetch-depth: 0)." }
    # owner/repo/.github/workflows/adr.yml@refs/heads/main
    $workflow = "$env:GITHUB_WORKFLOW_REF" -match '^[^/]+/[^/]+/(?<path>.+?)@' ? $Matches.path : '.github/workflows'
    $changed = @(git diff --name-only --no-renames $mergeBase HEAD -- docs/adr $workflow)
    if ($LASTEXITCODE) { throw "git diff failed: $LASTEXITCODE" }
    if (-not $changed.Count) {
        Write-Output "Nothing to check: docs/adr and $workflow didn't change"
        exit 0
    }
    $parameters.BaseRef = $base
}
& (Join-Path $PSScriptRoot 'Test-Adr.ps1') @parameters
exit $LASTEXITCODE
