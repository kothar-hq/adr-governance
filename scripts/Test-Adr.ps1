#!/usr/bin/env pwsh
<#
.SYNOPSIS
Checks a repository's Architecture Decision Records against the shared rules (PLT-0001).
.DESCRIPTION
Reads every Markdown file under docs/adr that git tracks or would track, and checks:
- its name matches the repository's format, and its number is unique
- its header has one valid date and one status: Proposed, Accepted or Superseded
- it isn't Proposed when its content is headed for the main branch
- Superseded by and Amended by lines link an ADR that exists
- docs/adr/README.md lists it once, with the same status, and links no ADR that doesn't exist
- an ADR that is Accepted or Superseded in the base changes only its Status, Superseded by and Amended by lines, and
  isn't deleted or renamed

The header is the part of an ADR above its first level-2 heading.

Needs git, and enough history to find the merge base with the base commit. Writes "ADR validation passed", or "ADR
validation failed:" and one "- <path>: <problem>" line per problem. On GitHub Actions it also annotates each file. The
exit code is 0 when the ADRs pass and 1 when they don't. A wrong parameter or a failing git command throws.
.PARAMETER RepositoryRoot
The git repository to check. Defaults to the current folder.
.PARAMETER Format
categorized: docs/adr/<category>/<PREFIX>-NNNN-kebab-title.md with **Status:** and **Date:** lines.
numbered: docs/adr/NNNN-kebab-title.md with "- Status:" and "- Date:" list items.
.PARAMETER Category
The categories of the categorized format, as folder=PREFIX. Takes an array, or one string separated by commas or line
breaks. Defaults to operational=OP, business=BIZ, product=PRD, security=SEC, platform=PLT and data-governance=DAT.
.PARAMETER IgnoreFolder
Folders under docs/adr that hold no ADRs of this repository. Takes an array, or one string separated by commas or line
breaks. Defaults to templates.
.PARAMETER BaseRef
The commit or branch to compare with. The comparison uses its merge base with HEAD. Without it, origin/<MainBranch> is
used if it exists, and otherwise nothing is compared and a warning says so.
.PARAMETER TargetBranch
The branch this content is headed for: a pull request's base branch, or the branch itself. Defaults to the current
branch. When it is MainBranch, a Proposed ADR fails.
.PARAMETER MainBranch
The repository's main branch. Defaults to main.
.EXAMPLE
./scripts/Test-Adr.ps1 -RepositoryRoot ../my-repo -Format numbered
.EXAMPLE
./scripts/Test-Adr.ps1 -Category 'operational=OP,platform=PLT,formats=FMT' -TargetBranch main
Checks a feature branch as its pull request into main will be checked.
#>
#Requires -Version 7.4
[CmdletBinding()]
param(
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$RepositoryRoot = (Get-Location).ProviderPath,
    [ValidateSet('categorized', 'numbered')][string]$Format = 'categorized',
    [string[]]$Category = @('operational=OP', 'business=BIZ', 'product=PRD', 'security=SEC', 'platform=PLT', 'data-governance=DAT'),
    [AllowEmptyString()][string[]]$IgnoreFolder = @('templates'),
    [AllowEmptyString()][string]$BaseRef = '',
    [AllowEmptyString()][string]$TargetBranch = '',
    [ValidateNotNullOrEmpty()][string]$MainBranch = 'main'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$adrRoot = 'docs/adr'
$indexPath = "$adrRoot/README.md"
$statuses = 'Proposed', 'Accepted', 'Superseded'
$frozenStatuses = 'Accepted', 'Superseded'
$problems = [System.Collections.Generic.List[pscustomobject]]::new()

# Runs git in the repository and returns its exit code, output and error text. Output is decoded as UTF-8.
function Invoke-Git {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string[]]$Argument, [switch]$AllowFailure)
    $info = [Diagnostics.ProcessStartInfo]::new('git')
    $info.WorkingDirectory = (Resolve-Path -LiteralPath $RepositoryRoot).ProviderPath
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($item in $Argument) { $info.ArgumentList.Add($item) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $errorTask = $process.StandardError.ReadToEndAsync()
        $output = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        $errorText = $errorTask.GetAwaiter().GetResult().Trim()
        if ($process.ExitCode -and -not $AllowFailure) { throw "git $($Argument -join ' ') failed: $errorText" }
        [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $output }
    }
    finally {
        $process.Dispose()
    }
}

# The paths in a NUL-separated git listing, which git never quotes.
function Get-GitPath {
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string[]]$Argument)
    (Invoke-Git -Argument $Argument).Output.Split([char]0, [StringSplitOptions]::RemoveEmptyEntries)
}

function Add-Problem {
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Message)
    $problems.Add([pscustomobject]@{ Path = $Path; Message = $Message })
}

# One setting as a list, whether it came as an array or as one string from an action input or a command line.
function Split-Setting {
    [CmdletBinding()]
    [OutputType([string[]])]
    param([AllowEmptyCollection()][AllowEmptyString()][string[]]$Value)
    $Value -split '[,\r\n]' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

function Get-CategoryMap {
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.Dictionary[string, string]])]
    param([AllowEmptyCollection()][AllowEmptyString()][string[]]$Value)
    $map = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($item in Split-Setting -Value $Value) {
        if ($item -cnotmatch '^(?<folder>[a-z0-9]+(-[a-z0-9]+)*)=(?<prefix>[A-Z][A-Z0-9]*)$') {
            throw "Category '$item' must look like folder=PREFIX, for example operational=OP"
        }
        if ($map.ContainsKey($Matches.folder)) { throw "Category '$($Matches.folder)' is listed twice" }
        if ($map.Values -ccontains $Matches.prefix) { throw "Prefix '$($Matches.prefix)' is listed twice" }
        $map[$Matches.folder] = $Matches.prefix
    }
    if (-not $map.Count) { throw 'The categorized format needs at least one category' }
    $map
}

# What a path under docs/adr is: $null when it isn't this check's business, otherwise its number's scope and number, or
# the reason its name is wrong.
function Get-AdrName {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -notmatch '\.md$' -or $Path -ceq $indexPath) { return }
    $relative = $Path.Substring($adrRoot.Length + 1)
    foreach ($folder in $ignored) { if ($relative.StartsWith("$folder/", [StringComparison]::Ordinal)) { return } }
    $title = '[a-z0-9]+(-[a-z0-9]+)*\.md$'
    $problem = $null
    $scope = ''
    $number = $null
    if ($Format -ceq 'numbered') {
        if ($relative -cmatch "^(?<num>\d{4})-$title") { $number = $Matches.num }
        else { $problem = "the name must be $adrRoot/NNNN-kebab-title.md" }
    }
    else {
        $scope = $relative.Split('/')[0]
        if (-not $relative.Contains('/') -or -not $categories.ContainsKey($scope)) {
            $problem = "the folder must be one of the categories: $(($categories.Keys | Sort-Object) -join ', ')"
        }
        elseif ($relative -cmatch "^$scope/$($categories[$scope])-(?<num>\d{4})-$title") { $number = $Matches.num }
        else { $problem = "the name must be $adrRoot/$scope/$($categories[$scope])-NNNN-kebab-title.md" }
    }
    [pscustomobject]@{ Scope = $scope; Number = $number; Problem = $problem }
}

# An ADR's text in its two parts, with the header's fields read.
function ConvertFrom-Adr {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $Text = $Text.TrimStart([char]0xFEFF).Replace("`r`n", "`n")
    $heading = [regex]::Match($Text, '(?m)^## ')
    $header = if ($heading.Success) { $Text.Substring(0, $heading.Index) } else { $Text }
    $fields = @{}
    foreach ($name in 'Status', 'Date', 'Superseded by', 'Amended by') {
        $fields[$name] = @([regex]::Matches($header, (Get-FieldPattern -Name $name)) | ForEach-Object { $_.Groups['value'].Value.Trim() })
    }
    [pscustomobject]@{ Header = $header; Body = $Text.Substring($header.Length); Fields = $fields }
}

# Matches a whole header line, with its line break, so that removing it leaves no gap in a list.
function Get-FieldPattern {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Name)
    $start = if ($Format -ceq 'numbered') { "- ${Name}:" } else { "\*\*${Name}:\*\*" }
    "(?m)^$start(?<value>[^\n]*)(\n|\z)"
}

# The part of an ADR that may not change once it is accepted.
function Get-FrozenText {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][pscustomobject]$Adr, [Parameter(Mandatory)][string[]]$Except)
    $header = $Adr.Header
    foreach ($name in $Except) { $header = [regex]::Replace($header, (Get-FieldPattern -Name $name), '') }
    [regex]::Replace("$header$($Adr.Body)", '\n{3,}', "`n`n").Trim()
}

function Test-AdrDate {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Value)
    $parsed = [datetime]::MinValue
    $Value.Count -eq 1 -and $Value[0] -cmatch '^\d{4}-\d{2}-\d{2}$' -and [datetime]::TryParseExact(
        $Value[0], 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)
}

# The repository paths that Markdown links in a text point to, resolved from a folder. Web links and anchors are left out.
function Get-LinkedPath {
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][string]$Folder)
    foreach ($match in [regex]::Matches($Text, '\]\(\s*<?(?<target>[^)\s>]+)')) {
        $target = $match.Groups['target'].Value.Split('#')[0]
        if (-not $target -or $target -match '^([a-z][a-z0-9+.-]*:|/)') { continue }
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($part in "$Folder/$([uri]::UnescapeDataString($target))".Split('/')) {
            if ($part -ceq '..' -and $parts.Count) { $parts.RemoveAt($parts.Count - 1) }
            elseif ($part -and $part -cne '.') { $parts.Add($part) }
        }
        $parts -join '/'
    }
}

# Superseded by and Amended by: the value has to link an ADR of this repository other than the one it is in.
function Test-AdrReference {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Value, [Parameter(Mandatory)][string]$Path)
    $folder = $Path.Substring(0, $Path.LastIndexOf('/'))
    $linked = @(Get-LinkedPath -Text $Value -Folder $folder)
    $linked.Count -and -not @($linked | Where-Object { $_ -ceq $Path -or -not $adrs.ContainsKey($_) }).Count
}

function Test-AdrHeader {
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][pscustomobject]$Adr)
    $label = if ($Format -ceq 'numbered') { '- {0}:' } else { '**{0}:**' }
    if (-not (Test-AdrDate -Value $Adr.Fields['Date'])) {
        Add-Problem -Path $Path -Message "the header needs one '$($label -f 'Date') YYYY-MM-DD' line with a real date"
    }
    $status = $Adr.Fields['Status']
    if ($status.Count -ne 1) {
        Add-Problem -Path $Path -Message "the header needs one '$($label -f 'Status')' line (found $($status.Count))"
    }
    elseif ($status[0] -cnotin $statuses) {
        Add-Problem -Path $Path -Message "the status must be exactly Proposed, Accepted or Superseded (got '$($status[0])')"
    }
    elseif ($status[0] -ceq 'Proposed' -and $TargetBranch -ceq $MainBranch) {
        Add-Problem -Path $Path -Message "a Proposed ADR can't be on or merge into $MainBranch; accept it first"
    }
    $none = '', '-', [string][char]0x2013, [string][char]0x2014 # the templates write a dash for "none"
    $superseded = @($Adr.Fields['Superseded by'] | Where-Object { $_ -cnotin $none })
    $amended = @($Adr.Fields['Amended by'] | Where-Object { $_ -cnotin $none })
    if ($status.Count -eq 1 -and $status[0] -ceq 'Superseded' -and -not $superseded.Count) {
        Add-Problem -Path $Path -Message "a Superseded ADR needs a '$($label -f 'Superseded by')' line that links its replacement"
    }
    foreach ($value in $superseded) {
        if (-not (Test-AdrReference -Value $value -Path $Path)) { Add-Problem -Path $Path -Message "Superseded by must link another ADR that exists (got '$value')" }
    }
    foreach ($value in $amended) {
        if (-not (Test-AdrReference -Value $value -Path $Path)) { Add-Problem -Path $Path -Message "Amended by must link another ADR that exists (got '$value')" }
    }
}

function Test-AdrIndex {
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $listed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $statusColumn = -1
    $inTable = $false
    $fence = $null
    foreach ($line in $Text.Replace("`r`n", "`n").Split("`n")) {
        if ($line -match '^\s*(?<mark>`{3,}|~{3,})') {
            if (-not $fence) { $fence = $Matches.mark.Substring(0, 3) }
            elseif ($Matches.mark.StartsWith($fence, [StringComparison]::Ordinal)) { $fence = $null }
            continue
        }
        if ($fence) { continue }
        $linked = @(Get-LinkedPath -Text $line -Folder $adrRoot)
        foreach ($path in $linked) {
            if ($path -notmatch '\.md$' -or -not $path.StartsWith("$adrRoot/", [StringComparison]::Ordinal)) { continue }
            if (-not (Test-Path -LiteralPath (Join-Path $RepositoryRoot $path) -PathType Leaf)) {
                Add-Problem -Path $indexPath -Message "links $path, which doesn't exist"
            }
        }
        if ($line -notmatch '^\s*\|') { $inTable = $false; $statusColumn = -1; continue }
        $cells = @([regex]::Split($line.Trim().Trim('|'), '(?<!\\)\|') | ForEach-Object { $_.Trim() })
        if (-not $inTable) { $inTable = $true; $statusColumn = [array]::IndexOf($cells, 'Status'); continue }
        if ($statusColumn -lt 0) { continue }
        $path = $linked | Where-Object { $adrs.ContainsKey($_) } | Select-Object -First 1
        if (-not $path) { continue }
        if (-not $listed.Add($path)) { Add-Problem -Path $indexPath -Message "lists $path more than once"; continue }
        $status = $adrs[$path].Fields['Status']
        $shown = if ($statusColumn -lt $cells.Count) { $cells[$statusColumn] } else { '' }
        if ($status.Count -eq 1 -and $shown -cne $status[0]) {
            Add-Problem -Path $indexPath -Message "says '$shown' for $path, whose status is '$($status[0])'"
        }
    }
    foreach ($path in $adrs.Keys | Sort-Object) {
        if (-not $listed.Contains($path)) { Add-Problem -Path $indexPath -Message "doesn't list $path in a table with a Status column" }
    }
}

# The commit to compare with, or $null when there is none.
function Resolve-MergeBase {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Reference, [switch]$Required)
    $known = Invoke-Git -AllowFailure -Argument 'rev-parse', '--verify', '--quiet', '--end-of-options', "$Reference^{commit}"
    if ($known.ExitCode) {
        if ($Required) { throw "The base '$Reference' isn't in this clone. Check out the full history (fetch-depth: 0)." }
        return
    }
    $base = Invoke-Git -AllowFailure -Argument 'merge-base', $known.Output.Trim(), 'HEAD'
    if ($base.ExitCode) { throw "HEAD and '$Reference' have no common commit. Check out the full history (fetch-depth: 0)." }
    $base.Output.Trim()
}

function Test-AdrHistory {
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][string]$Base)
    foreach ($path in Get-GitPath -Argument 'diff', '--name-only', '--no-renames', '--diff-filter=MDT', '-z', $Base, '--', $adrRoot) {
        $name = Get-AdrName -Path $path
        if (-not $name -or $name.Problem) { continue }
        $old = ConvertFrom-Adr -Text (Invoke-Git -Argument 'show', "${Base}:$path").Output
        # The first word, so that a status with free text, from before a repository adopted the rules, still counts
        $oldStatus = if ($old.Fields['Status'].Count -and $old.Fields['Status'][0] -match '^(Proposed|Accepted|Superseded)\b') { $Matches[1] } else { '' }
        if ($oldStatus -notin $frozenStatuses) { continue }
        if (-not $adrs.ContainsKey($path)) {
            Add-Problem -Path $path -Message "an $oldStatus ADR can't be deleted or renamed; supersede it instead"
            continue
        }
        $new = $adrs[$path]
        $except = @('Status', 'Superseded by', 'Amended by')
        # A record without a valid date can be given one
        if (-not (Test-AdrDate -Value $old.Fields['Date'])) { $except += 'Date' }
        if ((Get-FrozenText -Adr $old -Except $except) -cne (Get-FrozenText -Adr $new -Except $except)) {
            Add-Problem -Path $path -Message "an $oldStatus ADR is frozen: only its Status, Superseded by and Amended by lines may change. Write a new ADR instead"
        }
        $newStatus = $new.Fields['Status'].Count ? $new.Fields['Status'][0] : ''
        if ($newStatus -cin $statuses -and $newStatus -ne $oldStatus -and $newStatus -cne 'Superseded') {
            Add-Problem -Path $path -Message "the status can't go from $oldStatus back to $newStatus"
        }
    }
}

$categories = if ($Format -ceq 'categorized') { Get-CategoryMap -Value $Category } else { @{} }
$ignored = @(Split-Setting -Value $IgnoreFolder | ForEach-Object { $_.Replace('\', '/').Trim('/') })
if (-not $TargetBranch) {
    $current = Invoke-Git -AllowFailure -Argument 'symbolic-ref', '--quiet', '--short', 'HEAD'
    $TargetBranch = $current.Output.Trim()
}

# docs/adr has to be read from the top of the repository, because git lists paths from the folder it runs in
if ((Invoke-Git -Argument 'rev-parse', '--show-prefix').Output.Trim()) { throw "$RepositoryRoot isn't the top folder of a git repository" }

$files = @(Get-GitPath -Argument 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', $adrRoot |
        Sort-Object -Unique -CaseSensitive | Where-Object { Test-Path -LiteralPath (Join-Path $RepositoryRoot $_) -PathType Leaf })
$adrs = [System.Collections.Generic.Dictionary[string, pscustomobject]]::new([StringComparer]::Ordinal)
$numbers = [System.Collections.Generic.Dictionary[string, string]]::new([StringComparer]::Ordinal)
foreach ($path in $files) {
    $name = Get-AdrName -Path $path
    if (-not $name) { continue }
    if ($name.Problem) { Add-Problem -Path $path -Message $name.Problem; continue }
    $key = "$($name.Scope)/$($name.Number)"
    if ($numbers.ContainsKey($key)) { Add-Problem -Path $path -Message "number $($name.Number) is already used by $($numbers[$key])" }
    else { $numbers[$key] = $path }
    $adrs[$path] = ConvertFrom-Adr -Text ([IO.File]::ReadAllText((Join-Path $RepositoryRoot $path)))
}
foreach ($path in $adrs.Keys | Sort-Object) { Test-AdrHeader -Path $path -Adr $adrs[$path] }

if (-not $adrs.Count -and -not $problems.Count) { Add-Problem -Path $adrRoot -Message 'has no ADRs' }
if ($files -ccontains $indexPath) { Test-AdrIndex -Text ([IO.File]::ReadAllText((Join-Path $RepositoryRoot $indexPath))) }
else { Add-Problem -Path $indexPath -Message 'is missing; it has to list every ADR' }

$base = if ($BaseRef) { Resolve-MergeBase -Reference $BaseRef -Required } else { Resolve-MergeBase -Reference "origin/$MainBranch" }
if ($base) { Test-AdrHistory -Base $base }
else { Write-Warning "There is no origin/$MainBranch to compare with, so changes to accepted ADRs weren't checked" }

if ($problems.Count) {
    Write-Output 'ADR validation failed:'
    foreach ($problem in $problems) {
        Write-Output "- $($problem.Path): $($problem.Message)"
        if ($env:GITHUB_ACTIONS -eq 'true') {
            $file = $problem.Path.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A').Replace(':', '%3A').Replace(',', '%2C')
            $text = $problem.Message.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
            Write-Output "::error file=$file,title=ADR rules::$text"
        }
    }
    exit 1
}
Write-Output "ADR validation passed ($($adrs.Count) ADRs)"
exit 0
