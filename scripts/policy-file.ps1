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

function ConvertFrom-LgpoString {
    # LGPO.exe unescapes \\, \r and \n in SZ / EXSZ / MULTISZ text entries.
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Value
    )
    if ([string]::IsNullOrEmpty($Value)) { return '' }
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $Value.Length; $i++) {
        if ($Value[$i] -eq '\' -and ($i + 1) -lt $Value.Length) {
            $next = [string]$Value[$i + 1]
            $handled = $true
            switch -CaseSensitive ($next) {
                '\' { [void]$sb.Append('\') }
                'r' { [void]$sb.Append("`r") }
                'n' { [void]$sb.Append("`n") }
                default { $handled = $false }
            }
            if ($handled) {
                $i++
                continue
            }
        }
        [void]$sb.Append($Value[$i])
    }
    return $sb.ToString()
}

function Read-PolicyFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    $actionPattern = '^(DWORD:\d+|QWORD:\d+|SZ:.*|EXSZ:.*|MULTISZ:.*|DELETE|DELETEALLVALUES|CREATEKEY|DELETEKEYS)$'

    $resolvedPath = (Resolve-Path -LiteralPath $Path).ProviderPath
    $entries = New-Object System.Collections.Generic.List[object]
    $problems = New-Object System.Collections.Generic.List[string]
    $fileName = Split-Path -Leaf $Path

    $rawBytes = [System.IO.File]::ReadAllBytes($resolvedPath)
    if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
        $problems.Add("${fileName}:1: file starts with a UTF-8 BOM (EF BB BF); save as UTF-8 without BOM for LGPO.exe")
    }

    $lines = [System.IO.File]::ReadAllLines($resolvedPath)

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
        $brokenAt = -1
        for ($p = 0; $p -lt 3; $p++) {
            if ($parts[$p] -eq '' -or $parts[$p].StartsWith(';')) {
                $problems.Add("${fileName}:$($lineNumber + $p + 1): entry line is blank or commented out")
                if ($brokenAt -lt 0) { $brokenAt = $p }
            }
        }
        if ($brokenAt -ge 0) {
            # Resume right after the blank/commented line instead of skipping into the next entry
            $i += $brokenAt + 1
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

        if ($type -eq 'DWORD') {
            [uint32]$parsedDword = 0
            if (-not [uint32]::TryParse($data, [ref]$parsedDword)) {
                $problems.Add("${fileName}:$($lineNumber + 3): DWORD value '$data' is out of UInt32 range (0..4294967295)")
            }
        }
        elseif ($type -eq 'QWORD') {
            [uint64]$parsedQword = 0
            if (-not [uint64]::TryParse($data, [ref]$parsedQword)) {
                $problems.Add("${fileName}:$($lineNumber + 3): QWORD value '$data' is out of UInt64 range")
            }
        }
        elseif ($type -in 'SZ', 'EXSZ', 'MULTISZ') {
            for ($c = 0; $c -lt $data.Length; $c++) {
                if ($data[$c] -eq '\') {
                    $validEscapes = if ($type -eq 'MULTISZ') { @('\', 'r', 'n', '0') } else { @('\', 'r', 'n') }
                    if (($c + 1) -lt $data.Length -and $validEscapes -ccontains [string]$data[$c + 1]) {
                        $c++
                    }
                    else {
                        $problems.Add("${fileName}:$($lineNumber + 3): unescaped backslash in ${type} value (use '\\' for a literal backslash)")
                        break
                    }
                }
            }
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
