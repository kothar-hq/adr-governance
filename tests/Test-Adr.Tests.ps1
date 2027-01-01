<#
.SYNOPSIS
Pester tests for scripts/Test-Adr.ps1.
.DESCRIPTION
Runs the validator against throwaway git repositories in the temp folder, never this checkout. Needs git.
.EXAMPLE
Invoke-Pester -Path ./tests
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:validator = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Test-Adr.ps1'
    # Not TestDrive: Pester can't delete git's read-only object files
    $script:workRoot = Join-Path ([IO.Path]::GetTempPath()) "adr-tests-$([guid]::NewGuid().ToString('n'))"
    New-Item -ItemType Directory -Path $script:workRoot | Out-Null
    $script:savedActions = $env:GITHUB_ACTIONS
    $env:GITHUB_ACTIONS = $null

    function script:Invoke-TestGit([string]$Repository, [string[]]$Argument) {
        $output = git -C $Repository -c user.name=tests -c user.email=tests@example.invalid -c commit.gpgsign=false -c core.autocrlf=false @Argument 2>&1
        if ($LASTEXITCODE) { throw "git $($Argument -join ' ') failed: $output" }
        $output
    }

    function script:Set-TestFile([string]$Path, [string]$Text) {
        $full = Join-Path $script:repo $Path
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllText($full, $Text)
    }

    function script:Edit-TestFile([string]$Path, [string]$Old, [string]$New) {
        $full = Join-Path $script:repo $Path
        $text = [IO.File]::ReadAllText($full)
        if (-not $text.Contains($Old)) { throw "$Path has no '$Old'" }
        [IO.File]::WriteAllText($full, $text.Replace($Old, $New))
    }

    function script:Save-TestCommit([string]$Message = 'change') {
        Invoke-TestGit $script:repo 'add', '--all' | Out-Null
        Invoke-TestGit $script:repo 'commit', '--quiet', '--allow-empty', '-m', $Message | Out-Null
    }

    # Runs the validator and returns its exit code and report.
    function script:Invoke-Validator([hashtable]$Parameter = @{}) {
        $all = @{ RepositoryRoot = $script:repo; Format = $script:format } + $Parameter
        $output = & $script:validator @all 3>&1
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Report = @($output | ForEach-Object { "$_" }) -join "`n" }
    }

    $script:dash = [char]0x2014

    # main has an accepted ADR A, a superseded ADR S that A replaces, and a proposed ADR P, which only a repository that
    # hasn't adopted the rules has. The checked-out branch is topic, and origin/main is where it started.
    function script:New-TestRepository([string]$Format, [string]$Path) {
        $script:repo = $Path
        $script:format = $Format
        New-Item -ItemType Directory -Path $Path | Out-Null
        Invoke-TestGit $Path 'init', '--quiet', '--initial-branch=main' | Out-Null
        if ($Format -eq 'categorized') {
            $rows = '| Platform | [PLT-0001](platform/PLT-0001-a.md) | A | Accepted | 2027-01-01 |',
            '| Platform | [PLT-0002](platform/PLT-0002-s.md) | S | Superseded | 2027-01-01 |',
            '| Platform | [PLT-0004](platform/PLT-0004-p.md) | P | Proposed | 2027-01-01 |'
            Set-TestFile 'docs/adr/README.md' ("# ADRs`n`n| Category | ID | Title | Status | Date |`n| --- | --- | --- | --- | --- |`n" + ($rows -join "`n") + "`n")
            Set-TestFile 'docs/adr/platform/PLT-0001-a.md' "# PLT-0001: A`n`n**Date:** 2027-01-01`n**Status:** Accepted`n**Supersedes:** $dash`n**Superseded by:** $dash`n`n## Context`n`nWhy.`n"
            Set-TestFile 'docs/adr/platform/PLT-0002-s.md' "# PLT-0002: S`n`n**Date:** 2027-01-01`n**Status:** Superseded`n**Superseded by:** [PLT-0001](PLT-0001-a.md)`n`n## Context`n`nWhy.`n"
            Set-TestFile 'docs/adr/platform/PLT-0004-p.md' "# PLT-0004: P`n`n**Date:** 2027-01-01`n**Status:** Proposed`n`n## Context`n`nWhy.`n"
            Set-TestFile 'docs/adr/templates/platform.md' "# PLT-NNNN: Title`n"
        }
        else {
            $rows = '| 0001 | [A](0001-a.md) | Accepted | 2027-01-01 |', '| 0002 | [S](0002-s.md) | Superseded | 2027-01-01 |', '| 0004 | [P](0004-p.md) | Proposed | 2027-01-01 |'
            Set-TestFile 'docs/adr/README.md' ("# ADRs`n`n| Number | Title | Status | Date |`n| --- | --- | --- | --- |`n" + ($rows -join "`n") + "`n")
            Set-TestFile 'docs/adr/0001-a.md' "# 0001. A`n`n- Status: Accepted`n- Date: 2027-01-01`n- Deciders: us`n`n## Context`n`nWhy.`n"
            Set-TestFile 'docs/adr/0002-s.md' "# 0002. S`n`n- Status: Superseded`n- Date: 2027-01-01`n- Superseded by: [0001](0001-a.md), as to everything`n`n## Context`n`nWhy.`n"
            Set-TestFile 'docs/adr/0004-p.md' "# 0004. P`n`n- Status: Proposed`n- Date: 2027-01-01`n`n## Context`n`nWhy.`n"
        }
        Save-TestCommit 'base'
        Invoke-TestGit $Path 'update-ref', 'refs/remotes/origin/main', 'HEAD' | Out-Null
        Invoke-TestGit $Path 'switch', '--quiet', '-c', 'topic' | Out-Null
    }

    foreach ($kind in 'categorized', 'numbered') { New-TestRepository $kind (Join-Path $script:workRoot "template-$kind") }

    function script:Use-TestRepository([string]$Format) {
        $script:format = $Format
        $script:repo = Join-Path $script:workRoot ([guid]::NewGuid().ToString('n'))
        Copy-Item -LiteralPath (Join-Path $script:workRoot "template-$Format") -Destination $script:repo -Recurse -Force
    }
}

AfterAll {
    $env:GITHUB_ACTIONS = $script:savedActions
    Remove-Item -LiteralPath $script:workRoot -Recurse -Force
}

Describe 'Test-Adr.ps1, <format>' -ForEach @(
    @{ Format = 'categorized'; A = 'docs/adr/platform/PLT-0001-a.md'; S = 'docs/adr/platform/PLT-0002-s.md'; P = 'docs/adr/platform/PLT-0004-p.md'
        New = 'docs/adr/platform/PLT-0005-n.md'; Same = 'docs/adr/platform/PLT-0001-again.md'; Link = '[PLT-0004](PLT-0004-p.md)'; Dead = '[PLT-0009](PLT-0009-x.md)'; Self = '[PLT-0001](PLT-0001-a.md)'
        Accepted = '**Status:** Accepted'; Proposed = '**Status:** Proposed'; Superseded = '**Status:** Superseded'; Date = '**Date:** 2027-01-01'; Label = '**{0}:** {1}'
    }
    @{ Format = 'numbered'; A = 'docs/adr/0001-a.md'; S = 'docs/adr/0002-s.md'; P = 'docs/adr/0004-p.md'
        New = 'docs/adr/0005-n.md'; Same = 'docs/adr/0001-again.md'; Link = '[0004](0004-p.md)'; Dead = '[0009](0009-x.md)'; Self = '[0001](0001-a.md)'
        Accepted = '- Status: Accepted'; Proposed = '- Status: Proposed'; Superseded = '- Status: Superseded'; Date = '- Date: 2027-01-01'; Label = '- {0}: {1}'
    }
) {
    BeforeEach { Use-TestRepository $Format }

    It 'passes on a branch, with a gap in the numbers' {
        $result = Invoke-Validator
        $result.Report | Should -Be 'ADR validation passed (3 ADRs)'
        $result.ExitCode | Should -Be 0
    }

    Context 'Proposed' {
        It 'fails when the content is headed for main' {
            $result = Invoke-Validator @{ TargetBranch = 'main' }
            $result.ExitCode | Should -Be 1
            $result.Report | Should -Be "ADR validation failed:`n- ${P}: a Proposed ADR can't be on or merge into main; accept it first"
        }
        It 'fails on main itself' {
            Invoke-TestGit $repo 'switch', '--quiet', 'main'
            (Invoke-Validator).Report | Should -BeLike "*${P}: a Proposed ADR can't be on*"
        }
        It 'uses the main branch it is given' {
            (Invoke-Validator @{ TargetBranch = 'main'; MainBranch = 'trunk' }).ExitCode | Should -Be 0
        }
    }

    Context 'the merge base' {
        It 'lets a Proposed ADR be edited and accepted' {
            Edit-TestFile $P 'Why.' 'A better reason.'
            Edit-TestFile $P $Proposed $Accepted
            Edit-TestFile 'docs/adr/README.md' 'Proposed' 'Accepted'
            Save-TestCommit
            $result = Invoke-Validator @{ TargetBranch = 'main' }
            $result.Report | Should -Be 'ADR validation passed (3 ADRs)'
        }
        It 'lets a Proposed ADR be deleted' {
            Remove-Item (Join-Path $repo $P)
            $index = Join-Path $repo 'docs/adr/README.md'
            [IO.File]::WriteAllLines($index, @([IO.File]::ReadAllLines($index) | Where-Object { $_ -notmatch '0004' }))
            Save-TestCommit
            (Invoke-Validator).Report | Should -Be 'ADR validation passed (2 ADRs)'
        }
        It 'rejects an edit to an <_> ADR, committed or not' -ForEach 'Accepted', 'Superseded' {
            $path = $_ -eq 'Accepted' ? $A : $S
            Edit-TestFile $path 'Why.' 'Another reason.'
            (Invoke-Validator).Report | Should -BeLike "*${path}: an $_ ADR is frozen*"
            Save-TestCommit
            (Invoke-Validator).Report | Should -BeLike "*${path}: an $_ ADR is frozen*"
        }
        It 'rejects it in a detached checkout of a pull request merge' {
            Edit-TestFile $A 'Why.' 'Another reason.'
            Save-TestCommit
            Invoke-TestGit $repo 'switch', '--quiet', '--detach', 'main'
            Invoke-TestGit $repo 'merge', '--quiet', '--no-ff', '-m', 'merge', 'topic'
            (Invoke-Validator @{ BaseRef = 'origin/main'; TargetBranch = 'main' }).Report | Should -BeLike "*${A}: an Accepted ADR is frozen*"
        }
        It 'ignores what changed on main after the branch started' {
            Invoke-TestGit $repo 'switch', '--quiet', 'main'
            Edit-TestFile $A 'Why.' 'Changed on main.'
            Save-TestCommit
            Invoke-TestGit $repo 'update-ref', 'refs/remotes/origin/main', 'HEAD'
            Invoke-TestGit $repo 'switch', '--quiet', 'topic'
            (Invoke-Validator).ExitCode | Should -Be 0
        }
        It 'rejects a changed date' {
            Edit-TestFile $A $Date $Date.Replace('01-01', '01-02')
            (Invoke-Validator).Report | Should -BeLike "*${A}: an Accepted ADR is frozen*"
        }
        It 'rejects a status-like line added to the body' {
            Edit-TestFile $A 'Why.' "Why.`n$Accepted"
            (Invoke-Validator).Report | Should -BeLike "*${A}: an Accepted ADR is frozen*"
        }
        It 'accepts changed line endings' {
            Edit-TestFile $A "`n" "`r`n"
            (Invoke-Validator).ExitCode | Should -Be 0
        }
        It 'rejects a deleted accepted ADR' {
            Remove-Item (Join-Path $repo $A)
            (Invoke-Validator).Report | Should -BeLike "*${A}: an Accepted ADR can't be deleted or renamed*"
        }
        It 'rejects a renamed accepted ADR' {
            Invoke-TestGit $repo 'mv', $A, $A.Replace('-a.md', '-b.md')
            (Invoke-Validator).Report | Should -BeLike "*${A}: an Accepted ADR can't be deleted or renamed*"
        }
        It 'rejects Accepted going back to Proposed' {
            Edit-TestFile $A $Accepted $Proposed
            (Invoke-Validator).Report | Should -BeLike "*${A}: the status can't go from Accepted back to Proposed*"
        }
        It 'accepts an Amended by line, and a supersession' {
            Edit-TestFile $A $Accepted ("$Superseded`n" + ($Label -f 'Amended by', "$Link, in part"))
            if ($Format -eq 'categorized') { Edit-TestFile $A "**Superseded by:** $dash" "**Superseded by:** $Link" }
            else { Edit-TestFile $A '- Deciders: us' "- Superseded by: $Link`n- Deciders: us" }
            Edit-TestFile 'docs/adr/README.md' 'Accepted' 'Superseded'
            (Invoke-Validator).Report | Should -Be 'ADR validation passed (3 ADRs)'
        }
        It 'lets a repository that adopts the rules fix free text and a missing date' {
            Edit-TestFile $A $Accepted "$Accepted, amended by $Link"
            Edit-TestFile $A "$Date`n" ''
            Save-TestCommit
            Invoke-TestGit $repo 'update-ref', 'refs/remotes/origin/main', 'HEAD'
            (Invoke-Validator).Report | Should -BeLike '*the status must be exactly*'
            Edit-TestFile $A "$Accepted, amended by $Link" "$Accepted`n$Date`n$($Label -f 'Amended by', $Link)"
            (Invoke-Validator).Report | Should -Be 'ADR validation passed (3 ADRs)'
            Edit-TestFile $A 'Why.' 'Another reason.'
            (Invoke-Validator).Report | Should -BeLike '*is frozen*'
        }
        It 'warns when there is nothing to compare with' {
            Invoke-TestGit $repo 'update-ref', '-d', 'refs/remotes/origin/main'
            $result = Invoke-Validator
            $result.ExitCode | Should -Be 0
            $result.Report | Should -BeLike "*changes to accepted ADRs weren't checked*"
        }
        It 'throws for a base that is not in the clone' {
            { Invoke-Validator @{ BaseRef = 'origin/nope' } } | Should -Throw '*fetch-depth: 0*'
        }
        It 'throws for a base without a common commit' {
            Invoke-TestGit $repo 'switch', '--quiet', '--orphan', 'other'
            Save-TestCommit
            Invoke-TestGit $repo 'switch', '--quiet', 'topic'
            { Invoke-Validator @{ BaseRef = 'other' } } | Should -Throw '*no common commit*'
        }
    }

    Context 'the header' {
        It 'rejects <What>' -ForEach @(
            @{ What = 'a missing status'; Line = 'Accepted'; With = { '' }; Expected = '*line (found 0)*' }
            @{ What = 'two statuses'; Line = 'Accepted'; With = { "$Accepted`n$Accepted" }; Expected = '*line (found 2)*' }
            @{ What = 'an unknown status'; Line = 'Accepted'; With = { $Accepted.Replace('Accepted', 'Deprecated') }; Expected = "*(got 'Deprecated')*" }
            @{ What = 'text after the status'; Line = 'Accepted'; With = { "$Accepted, mostly" }; Expected = "*(got 'Accepted, mostly')*" }
            @{ What = 'a missing date'; Line = 'Date'; With = { '' }; Expected = '*with a real date*' }
            @{ What = 'an impossible date'; Line = 'Date'; With = { $Date.Replace('01-01', '02-30') }; Expected = '*with a real date*' }
            @{ What = 'a supersession without a link'; Line = 'Accepted'; With = { $Superseded }; Expected = "*needs a '*Superseded by*' line*" }
            @{ What = 'an amendment without a link'; Line = 'Accepted'; With = { "$Accepted`n$($Label -f 'Amended by', '0004')" }; Expected = "*Amended by must link*(got '0004')*" }
            @{ What = 'an amendment by an ADR that does not exist'; Line = 'Accepted'; With = { "$Accepted`n$($Label -f 'Amended by', $Dead)" }; Expected = '*Amended by must link*' }
            @{ What = 'a supersession by itself'; Line = 'Accepted'; With = { "$Superseded`n$($Label -f 'Superseded by', $Self)" }; Expected = '*Superseded by must link*' }
        ) {
            $old = $Line -eq 'Date' ? $Date : $Accepted
            Edit-TestFile $A $old (& $With)
            $result = Invoke-Validator
            $result.ExitCode | Should -Be 1
            $result.Report | Should -BeLike $Expected
        }
        It 'ignores a status in the body' {
            Edit-TestFile $P 'Why.' "For example:`n`n$Superseded"
            (Invoke-Validator).ExitCode | Should -Be 0
        }
    }

    Context 'names and the index' {
        It 'rejects a number that is used twice' {
            Copy-Item (Join-Path $repo $A) (Join-Path $repo $Same)
            (Invoke-Validator).Report | Should -BeLike '*number 0001 is already used by*'
        }
        It 'rejects an ADR that is not in the index' {
            Copy-Item (Join-Path $repo $P) (Join-Path $repo $New)
            (Invoke-Validator).Report | Should -BeLike "*docs/adr/README.md: doesn't list $New*"
        }
        It 'rejects a status that differs in the index' {
            Edit-TestFile 'docs/adr/README.md' 'Superseded' 'Accepted'
            (Invoke-Validator).Report | Should -BeLike "*says 'Accepted' for $S, whose status is 'Superseded'*"
        }
        It 'rejects a dead link in the index' {
            Edit-TestFile 'docs/adr/README.md' "# ADRs`n" "# ADRs`n`nSee [this](0099-gone.md).`n"
            (Invoke-Validator).Report | Should -BeLike "*links docs/adr/0099-gone.md, which doesn't exist*"
        }
        It 'rejects an ADR that is listed twice' {
            $index = Join-Path $repo 'docs/adr/README.md'
            [IO.File]::AppendAllText($index, ([IO.File]::ReadAllLines($index)[-1] + "`n"))
            (Invoke-Validator).Report | Should -BeLike "*lists $P more than once*"
        }
        It 'skips code blocks, and tables without a Status column' {
            [IO.File]::AppendAllText((Join-Path $repo 'docs/adr/README.md'), "`n``````text`n[x](0099-gone.md)`n```````n`n| Folder |`n| --- |`n| [A]($($A.Substring(9))) |`n")
            (Invoke-Validator).Report | Should -Be 'ADR validation passed (3 ADRs)'
        }
        It 'rejects a missing index' {
            Remove-Item (Join-Path $repo 'docs/adr/README.md')
            (Invoke-Validator).Report | Should -BeLike '*docs/adr/README.md: is missing*'
        }
        It 'rejects a repository without ADRs' {
            Invoke-TestGit $repo 'update-ref', '-d', 'refs/remotes/origin/main'
            Remove-Item (Join-Path $repo 'docs') -Recurse
            (Invoke-Validator).Report | Should -BeLike '*docs/adr: has no ADRs*'
        }
        It 'ignores the folders it is told to, and files that are not Markdown' {
            Set-TestFile 'docs/adr/history/Old One.md' 'text'
            Set-TestFile 'docs/adr/diagram.svg' '<svg/>'
            (Invoke-Validator).Report | Should -BeLike '*docs/adr/history/Old One.md: the *'
            (Invoke-Validator @{ IgnoreFolder = "templates`nhistory/" }).ExitCode | Should -Be 0
        }
        It 'annotates the file on GitHub Actions' {
            Edit-TestFile $A $Accepted "$Accepted 100%"
            $env:GITHUB_ACTIONS = 'true'
            try { $result = Invoke-Validator } finally { $env:GITHUB_ACTIONS = $null }
            $result.Report | Should -BeLike "*::error file=$A,title=ADR rules::*(got 'Accepted 100%25')*"
        }
    }
}

Describe 'Test-Adr.ps1, names' {
    It 'rejects <Name> in the <Format> format' -ForEach @(
        @{ Format = 'categorized'; Name = 'PLT-0009-x.md'; Expected = '*the folder must be one of the categories*' }
        @{ Format = 'categorized'; Name = 'formats/FMT-0001-x.md'; Expected = '*the folder must be one of the categories*' }
        @{ Format = 'categorized'; Name = 'platform/OP-0009-x.md'; Expected = '*the name must be docs/adr/platform/PLT-NNNN-kebab-title.md*' }
        @{ Format = 'categorized'; Name = 'platform/PLT-9-x.md'; Expected = '*the name must be*' }
        @{ Format = 'categorized'; Name = 'platform/PLT-0009-Big.md'; Expected = '*the name must be*' }
        @{ Format = 'categorized'; Name = 'platform/deep/PLT-0009-x.md'; Expected = '*the name must be*' }
        @{ Format = 'numbered'; Name = '9-x.md'; Expected = '*the name must be docs/adr/NNNN-kebab-title.md*' }
        @{ Format = 'numbered'; Name = '0009_x.md'; Expected = '*the name must be*' }
        @{ Format = 'numbered'; Name = '0009-x.MD'; Expected = '*the name must be*' }
        @{ Format = 'numbered'; Name = 'sub/0009-x.md'; Expected = '*the name must be*' }
    ) {
        Use-TestRepository $Format
        Set-TestFile "docs/adr/$Name" 'text'
        $result = Invoke-Validator
        $result.ExitCode | Should -Be 1
        $result.Report | Should -BeLike $Expected
    }
}

Describe 'Test-Adr.ps1, settings' {
    BeforeEach { Use-TestRepository 'categorized' }

    It 'takes other categories, as one string' {
        Set-TestFile 'docs/adr/formats/FMT-0001-x.md' "# X`n`n**Date:** 2027-01-01`n**Status:** Accepted`n"
        [IO.File]::AppendAllText((Join-Path $repo 'docs/adr/README.md'), "| Format | [FMT-0001](formats/FMT-0001-x.md) | X | Accepted | 2027-01-01 |`n")
        (Invoke-Validator @{ Category = "platform=PLT, formats=FMT`n" }).Report | Should -Be 'ADR validation passed (4 ADRs)'
    }
    It 'follows a link into another category' {
        Set-TestFile 'docs/adr/formats/FMT-0001-x.md' "# X`n`n**Date:** 2027-01-01`n**Status:** Accepted`n**Amended by:** [PLT-0001](../platform/PLT-0001-a.md)`n"
        [IO.File]::AppendAllText((Join-Path $repo 'docs/adr/README.md'), "| Format | [FMT-0001](formats/FMT-0001-x.md) | X | Accepted | 2027-01-01 |`n")
        (Invoke-Validator @{ Category = 'platform=PLT', 'formats=FMT' }).ExitCode | Should -Be 0
    }
    It 'throws for the category <Value>' -ForEach @(
        @{ Value = 'platform'; Expected = '*must look like folder=PREFIX*' }
        @{ Value = 'platform=PLT,platform=OP'; Expected = "*'platform' is listed twice" }
        @{ Value = 'platform=PLT,other=PLT'; Expected = "*'PLT' is listed twice" }
        @{ Value = ''; Expected = '*at least one category' }
    ) {
        { Invoke-Validator @{ Category = $Value } } | Should -Throw $Expected
    }
    It 'throws outside the top folder of a repository' {
        { Invoke-Validator @{ RepositoryRoot = Join-Path $repo 'docs' } } | Should -Throw
        { & $script:validator -RepositoryRoot (Join-Path $repo 'docs') } | Should -Throw "*isn't the top folder*"
        { & $script:validator -RepositoryRoot $script:workRoot } | Should -Throw '*git rev-parse*'
    }
    It 'runs from a command line, with lists as one argument' {
        $output = pwsh -NoProfile -File $script:validator -RepositoryRoot $repo -Category 'platform=PLT,operational=OP' -TargetBranch main
        $LASTEXITCODE | Should -Be 1
        $output[0] | Should -Be 'ADR validation failed:'
    }
}
