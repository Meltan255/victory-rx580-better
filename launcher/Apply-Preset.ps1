# Merges an Old Wolf performance preset into rx580\live.txt.
#
#   .\Apply-Preset.ps1                      # safe preset
#   .\Apply-Preset.ps1 -Preset fast         # safe + CPU switches (experimental)
#   .\Apply-Preset.ps1 -Preset lowmem    # tighter texture cap + VRAM reserve
#   .\Apply-Preset.ps1 -Preset max       # lowmem + all CPU switches (16 GB machines)
#   .\Apply-Preset.ps1 -Revert              # back to the live.txt you had before
#   .\Apply-Preset.ps1 -LiveFile D:\OldWolf\rx580\live.txt
#
# The preset lines are written between two marker lines at the end of the file,
# so applying another preset replaces the previous one. Lines you already have
# for the same switches are dropped (the first time, the original file is kept
# as live.txt.orig for -Revert). Every other line stays as it is. Changes apply
# to a running game within about a second.
[CmdletBinding()]
param(
    [ValidateSet('safe', 'fast', 'lowmem', 'max')][string]$Preset = 'safe',
    [string]$LiveFile = '',
    [switch]$Revert
)
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($LiveFile)) { $LiveFile = Join-Path $here 'rx580\live.txt' }
if (-not (Test-Path -LiteralPath $LiveFile)) {
    throw "live file not found: $LiveFile (pass -LiveFile with the path to rx580\live.txt)"
}
$orig = "$LiveFile.orig"

if ($Revert) {
    if (-not (Test-Path -LiteralPath $orig)) { throw "no backup to restore: $orig" }
    Copy-Item -LiteralPath $orig -Destination $LiveFile -Force
    Write-Host "restored $LiveFile from $orig"
    return
}

$presetFile = Join-Path $here "presets\$Preset.txt"
if (-not (Test-Path -LiteralPath $presetFile)) { throw "preset not found: $presetFile" }

if (-not (Test-Path -LiteralPath $orig)) { Copy-Item -LiteralPath $LiveFile -Destination $orig }

# The switches the preset sets, and the lines to write.
$keys = New-Object System.Collections.Generic.List[string]
$block = New-Object System.Collections.Generic.List[string]
foreach ($line in [System.IO.File]::ReadAllLines($presetFile)) {
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=') {
        $keys.Add($Matches[1].ToLowerInvariant())
        $block.Add($line.Trim())
    }
}

# The current file without an earlier preset block and without the preset's switches.
$out = New-Object System.Collections.Generic.List[string]
$inBlock = $false
foreach ($line in [System.IO.File]::ReadAllLines($LiveFile)) {
    if ($line -match '^\s*#\s*>>> oldwolf-preset') { $inBlock = $true; continue }
    if ($line -match '^\s*#\s*<<< oldwolf-preset') { $inBlock = $false; continue }
    if ($inBlock) { continue }
    if ($line -match '^\s*([A-Za-z0-9_]+)\s*=') {
        if ($keys.Contains($Matches[1].ToLowerInvariant())) { continue }
    }
    $out.Add($line)
}
$out.Add("# >>> oldwolf-preset: $Preset")
foreach ($line in $block) { $out.Add($line) }
$out.Add('# <<< oldwolf-preset')

# UTF-8 without a byte order mark: the game reads the first line as it is.
[System.IO.File]::WriteAllLines($LiveFile, $out.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host "applied '$Preset' to $LiveFile ($($block.Count) switches)"
