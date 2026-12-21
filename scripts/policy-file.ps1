# Shared parser for LGPO.exe text files (policies\machine.txt, policies\user.txt).
# Dot-source it: . "$PSScriptRoot\policy-file.ps1"
#
# File format (LGPO.exe v3 "/r" input): blank lines and lines starting with ';' are
# ignored; every entry is exactly four lines:
#   Computer | User
#   registry key (relative to HKLM / HKCU)
#   value name
#   action (DWORD:n, SZ:text, DELETE, ...)
# LGPO.exe stops at the first malformed entry and leaves a truncated registry.pol,
# so Read-PolicyFile reports every structural problem instead of guessing.

function Read-PolicyFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    $actionPattern = '^(DWORD:\d+|QWORD:\d+|SZ:.*|EXSZ:.*|MULTISZ:.*|DELETE|DELETEALLVALUES|CREATEKEY|DELETEKEYS)$'

    # ReadAllLines honours UTF-8 and UTF-16 byte order marks.
    $lines = [System.IO.File]::ReadAllLines((Resolve-Path -LiteralPath $Path).ProviderPath)
    $entries = New-Object System.Collections.Generic.List[object]
    $problems = New-Object System.Collections.Generic.List[string]
    $fileName = Split-Path -Leaf $Path

    $i = 0
    while ($i -lt $lines.Count) {
        $text = $lines[$i].Trim()
        if ($text -eq '' -or $text.StartsWith(';')) {
            $i++
            continue
        }

        $lineNumber = $i + 1
        if ($text -ne 'Computer' -and $text -ne 'User') {
            $problems.Add("${fileName}:${lineNumber}: expected 'Computer' or 'User', found '$text' (half-commented entry?)")
            $i++
            continue
        }

        if ($i + 3 -ge $lines.Count) {
            $problems.Add("${fileName}:${lineNumber}: entry is cut short at the end of the file")
            break
        }

        $parts = @($lines[$i + 1].Trim(), $lines[$i + 2].Trim(), $lines[$i + 3].Trim())
        $broken = $false
        for ($p = 0; $p -lt 3; $p++) {
            if ($parts[$p] -eq '' -or $parts[$p].StartsWith(';')) {
                $problems.Add("${fileName}:$($lineNumber + $p + 1): entry line is blank or commented out")
                $broken = $true
            }
        }
        if ($broken) {
            $i += 4
            continue
        }

        $key = $parts[0]
        $name = $parts[1]
        $action = $parts[2]

        if ($key -match '^(HKLM|HKCU|HKEY_)') {
            $problems.Add("${fileName}:$($lineNumber + 1): key must be relative to the hive, without '$($Matches[1])'")
        }
        if ($action -notmatch $actionPattern) {
            $problems.Add("${fileName}:$($lineNumber + 3): unknown action '$action'")
        }
        if ($action -eq 'SZ:""') {
            $problems.Add("${fileName}:$($lineNumber + 3): 'SZ:`"`"' writes two quote characters; use 'SZ:' for an empty string")
        }

        $type = $action
        $data = $null
        if ($action -match '^([A-Z]+):(.*)$') {
            $type = $Matches[1]
            $data = $Matches[2]
        }

        $entries.Add([pscustomobject]@{
            File   = $fileName
            Line   = $lineNumber
            Scope  = $text
            Key    = $key
            Name   = $name
            Action = $action
            Type   = $type
            Data   = $data
        })
        $i += 4
    }

    [pscustomobject]@{
        Path     = $Path
        Entries  = $entries
        Problems = $problems
    }
}

function Test-PolicyFile {
    # Structural problems from Read-PolicyFile, plus mistakes LGPO.exe accepts silently:
    # duplicate values and entries whose scope does not match the file.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [ValidateSet('Computer', 'User', 'Any')][string]$ExpectedScope = 'Any'
    )

    $result = Read-PolicyFile -Path $Path
    $problems = New-Object System.Collections.Generic.List[string]
    foreach ($problem in $result.Problems) { $problems.Add($problem) }

    $seen = @{}
    foreach ($entry in $result.Entries) {
        if ($ExpectedScope -ne 'Any' -and $entry.Scope -ne $ExpectedScope) {
            $problems.Add("$($entry.File):$($entry.Line): '$($entry.Scope)' entry in the $ExpectedScope file; the hive comes from the registry.pol it is built into, not from this label")
        }
        $id = ("$($entry.Scope)|$($entry.Key)|$($entry.Name)").ToLowerInvariant()
        if ($seen.ContainsKey($id)) {
            $problems.Add("$($entry.File):$($entry.Line): duplicate of line $($seen[$id]) ($($entry.Key)\$($entry.Name))")
        }
        else {
            $seen[$id] = $entry.Line
        }
    }

    [pscustomobject]@{
        Path     = $Path
        Entries  = $result.Entries
        Problems = $problems
    }
}
