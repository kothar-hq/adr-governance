<#
.SYNOPSIS
Pester tests for scripts/Invoke-AdrAction.ps1, the composite action's entry point.
.DESCRIPTION
Runs it in throwaway git repositories with the environment GitHub Actions gives each event. Needs git.
.EXAMPLE
Invoke-Pester -Path ./tests
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:entry = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Invoke-AdrAction.ps1'
    $script:workRoot = Join-Path ([IO.Path]::GetTempPath()) "adr-action-tests-$([guid]::NewGuid().ToString('n'))"
    New-Item -ItemType Directory -Path $script:workRoot | Out-Null
    $script:names = 'ADR_FORMAT', 'ADR_CATEGORIES', 'ADR_IGNORED_FOLDERS', 'ADR_MAIN_BRANCH', 'GITHUB_ACTIONS', 'GITHUB_BASE_REF',
    'GITHUB_EVENT_NAME', 'GITHUB_EVENT_PATH', 'GITHUB_REF_NAME', 'GITHUB_WORKFLOW_REF'
    $script:saved = @{}
    foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }

    function script:Invoke-TestGit([string[]]$Argument) {
        $output = git -C $script:repo -c user.name=tests -c user.email=tests@example.invalid -c commit.gpgsign=false -c core.autocrlf=false @Argument 2>&1
        if ($LASTEXITCODE) { throw "git $($Argument -join ' ') failed: $output" }
        $output
    }
    function script:Save-TestFile([string]$Path, [string]$Text) {
        $full = Join-Path $script:repo $Path
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllText($full, $Text)
        Invoke-TestGit 'add', '--all' | Out-Null
        Invoke-TestGit 'commit', '--quiet', '-m', $Path | Out-Null
    }
    # Runs the entry point the way the runner does, with one event's environment
    function script:Invoke-Action([string]$EventName, [hashtable]$Payload = @{}, [hashtable]$Environment = @{}) {
        $eventPath = Join-Path $script:workRoot 'event.json'
        $Payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $eventPath
        $all = @{
            ADR_FORMAT = 'numbered'; ADR_IGNORED_FOLDERS = 'templates'; ADR_MAIN_BRANCH = 'main'; GITHUB_EVENT_NAME = $EventName
            GITHUB_EVENT_PATH = $eventPath; GITHUB_REF_NAME = 'topic'; GITHUB_WORKFLOW_REF = 'o/r/.github/workflows/adr.yml@refs/heads/topic'
        }
        foreach ($name in $Environment.Keys) { $all[$name] = $Environment[$name] }
        foreach ($name in $script:names) { [Environment]::SetEnvironmentVariable($name, $all[$name]) }
        Push-Location $script:repo
        try { $output = & $script:entry 3>&1 }
        finally { Pop-Location }
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Report = @($output | ForEach-Object { "$_" }) -join "`n" }
    }
    $script:pull = @{ GITHUB_BASE_REF = 'main'; GITHUB_REF_NAME = '1/merge' }
}

AfterAll {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $script:workRoot -Recurse -Force
}

Describe 'Invoke-AdrAction.ps1' {
    BeforeEach {
        $script:repo = Join-Path $script:workRoot ([guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $script:repo | Out-Null
        Invoke-TestGit 'init', '--quiet', '--initial-branch=main'
        Save-TestFile 'docs/adr/README.md' "# ADRs`n`n| Number | Title | Status |`n| --- | --- | --- |`n| 0001 | [A](0001-a.md) | Accepted |`n"
        Save-TestFile 'docs/adr/0001-a.md' "# 0001. A`n`n- Status: Accepted`n- Date: 2027-01-01`n`n## Context`n`nWhy.`n"
        Invoke-TestGit 'update-ref', 'refs/remotes/origin/main', 'HEAD'
        $script:before = Invoke-TestGit 'rev-parse', 'HEAD'
        Invoke-TestGit 'switch', '--quiet', '-c', 'topic'
    }

    It 'skips a pull request that changes neither the ADRs nor the workflow' {
        Save-TestFile '.github/workflows/other.yml' 'on: push'
        $result = Invoke-Action 'pull_request' -Environment $pull
        $result.ExitCode | Should -Be 0
        $result.Report | Should -Be "Nothing to check: docs/adr and .github/workflows/adr.yml didn't change"
    }
    It 'validates a pull request that changes the workflow' {
        Save-TestFile '.github/workflows/adr.yml' 'on: push'
        (Invoke-Action 'pull_request' -Environment $pull).Report | Should -Be 'ADR validation passed (1 ADRs)'
    }
    It 'rejects a rewritten accepted ADR in a pull request, and passes on the exit code' {
        Save-TestFile 'docs/adr/0001-a.md' "# 0001. A`n`n- Status: Accepted`n- Date: 2027-01-01`n`n## Context`n`nAnother reason.`n"
        $result = Invoke-Action 'pull_request' -Environment $pull
        $result.ExitCode | Should -Be 1
        $result.Report | Should -BeLike '*an Accepted ADR is frozen*'
    }
    It 'rejects a Proposed ADR only when the pull request goes into main' {
        Invoke-TestGit 'update-ref', 'refs/remotes/origin/lower', 'HEAD'
        Save-TestFile 'docs/adr/0002-b.md' "# 0002. B`n`n- Status: Proposed`n- Date: 2027-01-01`n"
        Save-TestFile 'docs/adr/README.md' "| Number | Title | Status |`n| --- | --- | --- |`n| 1 | [A](0001-a.md) | Accepted |`n| 2 | [B](0002-b.md) | Proposed |`n"
        (Invoke-Action 'pull_request' -Environment $pull).Report | Should -BeLike "*a Proposed ADR can't be on or merge into main*"
        (Invoke-Action 'pull_request' -Environment @{ GITHUB_BASE_REF = 'lower' }).ExitCode | Should -Be 0
    }
    It 'compares a push with the commit before it' {
        Save-TestFile 'docs/adr/0001-a.md' "# 0001. A`n`n- Status: Accepted`n- Date: 2027-01-01`n`n## Context`n`nAnother reason.`n"
        Invoke-TestGit 'update-ref', 'refs/remotes/origin/main', 'HEAD'
        (Invoke-Action 'push' -Payload @{ before = "$before" } -Environment @{ GITHUB_REF_NAME = 'main' }).Report | Should -BeLike '*is frozen*'
    }
    It 'validates a push without an earlier commit, with a warning' {
        $result = Invoke-Action 'push' -Payload @{ before = '0' * 40 } -Environment @{ GITHUB_REF_NAME = 'main' }
        $result.ExitCode | Should -Be 0
        $result.Report | Should -BeLike "::warning::*`nADR validation passed (1 ADRs)"
    }
    It 'validates a merge queue entry against its base' {
        Save-TestFile 'docs/adr/0001-a.md' "# 0001. A`n`n- Status: Proposed`n- Date: 2027-01-01`n`n## Context`n`nWhy.`n"
        $payload = @{ merge_group = @{ base_sha = "$before"; base_ref = 'refs/heads/main' } }
        $report = (Invoke-Action 'merge_group' -Payload $payload).Report
        $report | Should -BeLike "*can't be on or merge into main*"
        $report | Should -BeLike "*can't go from Accepted back to Proposed*"
    }
    It 'always validates a run by hand' {
        (Invoke-Action 'workflow_dispatch').Report | Should -Be 'ADR validation passed (1 ADRs)'
    }
    It 'passes the categories on' {
        (Invoke-Action 'workflow_dispatch' -Environment @{ ADR_FORMAT = 'categorized'; ADR_CATEGORIES = "platform=PLT`n" }).Report |
            Should -BeLike '*one of the categories: platform'
    }
    It 'throws for a base it cannot find' {
        { Invoke-Action 'pull_request' -Environment @{ GITHUB_BASE_REF = 'nope' } } | Should -Throw '*fetch-depth: 0*'
    }
    It 'throws for an event it does not support' {
        { Invoke-Action 'pull_request_target' -Environment $pull } | Should -Throw "*doesn't support*"
    }
}
