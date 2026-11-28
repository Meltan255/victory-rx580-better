# Prints the memory breakdown the runtime logs every few seconds: the last
# "video memory:" line of a run.log, one figure per line, so you can see what
# the RAM is spent on (title memory copies, list upload memory, Rust heap,
# placed textures, upload/readback/shared memory made, working set vs commit).
#
#   .\Show-Memory.ps1 -Log C:\path\to\run.log
#   .\Show-Memory.ps1 -Folder C:\path\to\logs      # newest run.log below it
#
# Paste the output when asking where the RAM goes.
[CmdletBinding()]
param(
    [string]$Log = '',
    [string]$Folder = ''
)
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrEmpty($Log)) {
    if ([string]::IsNullOrEmpty($Folder)) { throw 'pass -Log <run.log> or -Folder <logs folder>' }
    $found = Get-ChildItem -LiteralPath $Folder -Filter run.log -Recurse -File |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($null -eq $found) { throw "no run.log under $Folder" }
    $Log = $found.FullName
}
if (-not (Test-Path -LiteralPath $Log)) { throw "log not found: $Log" }

$line = Select-String -LiteralPath $Log -Pattern 'video memory:' | Select-Object -Last 1
if ($null -eq $line) { throw "no 'video memory:' line in $Log (play for a minute first)" }

Write-Host "log: $Log"
Write-Host "line $($line.LineNumber):"
$text = $line.Line -replace '^.*video memory:\s*', ''
foreach ($part in ($text -split '[,;]\s+')) {
    if ($part.Trim().Length -gt 0) { Write-Host "  $($part.Trim())" }
}
