# Finds the fastest live.txt switches for YOUR card by measuring them in game.
#
#   1. Start the game, stand still at a busy spot, do not move the camera.
#   2. .\Tune-Live.ps1
#
# Each switch is flipped, measured from the 5-second status lines in run.log,
# and kept only if the frame time drops by -MinGain percent while the draw
# count stays the same (a switch that stops drawing things is not a speedup).
# If the game dies, run the script again after restarting it: the switch that
# was on trial is skipped and your file is put back first.
[CmdletBinding()]
param(
    [string]$LiveFile = '',
    [string]$LogFolder = "$env:LOCALAPPDATA",
    [string]$Log = '',
    [string]$ProcessName = 'victory',
    [int]$Samples = 4,
    [int]$SettleSeconds = 20,
    [double]$MinGain = 4.0,
    [double]$DrawTolerance = 10.0
)
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $LiveFile) { $LiveFile = Join-Path $here 'rx580\live.txt' }
if (-not (Test-Path -LiteralPath $LiveFile)) { throw "live file not found: $LiveFile (pass -LiveFile)" }
$LiveFile = (Resolve-Path -LiteralPath $LiveFile).Path
$backup = "$LiveFile.pretune"
$trial = "$LiveFile.trial"
$skipFile = "$LiveFile.crashed"
$utf8 = New-Object System.Text.UTF8Encoding($false)

# A trial marker left behind means the last run did not finish: put the last
# good file back, and skip that switch from now on if the game had died.
if (Test-Path -LiteralPath $trial) {
    $left = [System.IO.File]::ReadAllLines($trial)
    [System.IO.File]::WriteAllLines($LiveFile, [string[]]@($left | Select-Object -Skip 1), $utf8)
    if (-not (Get-Process -Name $ProcessName -ErrorAction SilentlyContinue) -or $left[0] -like 'dead:*') {
        Add-Content -LiteralPath $skipFile -Value ($left[0] -replace '^dead:', '')
    }
    Remove-Item -LiteralPath $trial
}

if (-not (Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)) {
    throw "no '$ProcessName' process: start the game first"
}
if (-not $Log) {
    $found = Get-ChildItem -LiteralPath $LogFolder -Filter run.log -Recurse -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $found) { throw "no run.log under $LogFolder (pass -Log)" }
    $Log = $found.FullName
}
Write-Host "live: $LiveFile"
Write-Host "log:  $Log"
if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $LiveFile -Destination $backup }

$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$status = '(\d+\.\d) fps, (\d+\.\d) ms/frame .*?(\d+) draws/frame, dropped (\d+)'

function Get-Median([double[]]$values) {
    $s = @($values | Sort-Object)
    $n = $s.Count
    if ($n % 2) { return $s[($n - 1) / 2] }
    return ($s[$n / 2 - 1] + $s[$n / 2]) / 2
}

# Reads status lines written after now. $null if the game died or went silent.
function Measure-Frames {
    Start-Sleep -Seconds $SettleSeconds
    $stream = [System.IO.File]::Open($Log, 'Open', 'Read', 'ReadWrite')
    try {
        [void]$stream.Seek(0, 'End')
        $reader = New-Object System.IO.StreamReader($stream)
        $ms = @(); $draws = @(); $dropped = @(); $pending = ''
        $deadline = (Get-Date).AddSeconds(30 + 12 * $Samples)
        while ($ms.Count -lt $Samples) {
            if ((Get-Date) -gt $deadline) { return $null }
            if (-not (Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)) { return $null }
            $pending += $reader.ReadToEnd()
            while (($at = $pending.IndexOf("`n")) -ge 0) {
                $line = $pending.Substring(0, $at)
                $pending = $pending.Substring($at + 1)
                if ($line -match $status) {
                    $ms += [double]::Parse($Matches[2], $invariant)
                    $draws += [double]$Matches[3]
                    $dropped += [double]$Matches[4]
                }
            }
            Start-Sleep -Milliseconds 500
        }
        return [pscustomobject]@{
            Ms = Get-Median $ms; Draws = Get-Median $draws; Dropped = Get-Median $dropped
        }
    }
    finally { $stream.Dispose() }
}

# The value a switch has in the file now (later lines win), or '0'.
function Get-Value([string[]]$lines, [string]$key) {
    $value = '0'
    foreach ($line in $lines) {
        if ($line -match "^\s*$key\s*=\s*([^#\s]+)") { $value = $Matches[1] }
    }
    return $value
}

# Always writes the value, also 0: a removed line may leave the old value on.
function Set-Value([string[]]$lines, [string]$key, [string]$value) {
    $kept = @($lines | Where-Object { $_ -notmatch "^\s*$key\s*=" })
    return [string[]]($kept + "$key=$value")
}

# Switch, and the value that turns it on (parsers in crates\victory-gpu\src\live.rs).
$candidates = @(
    @('ms_vs', '1'), @('async_mesh', '1'), @('ei_merge', '2'), @('ei_flat', '1'),
    @('mesh_batch', '1'), @('work_pool', '1'), @('sync_pool', '1'), @('fast_guards', '1'),
    @('copy_fast', '1'), @('prep_cache_keep', '1'), @('find_fix', '1'), @('sync_needed', '1'),
    @('write_watch', '1'), @('hot_frames', '4'), @('late_wait', '1'), @('table_ring', '1'),
    @('late_fast', '1'), @('late_prewarm', '1'), @('diag_timers', '0'), @('evict_throttle', '1')
)

$crashed = @()
if (Test-Path -LiteralPath $skipFile) { $crashed = @(Get-Content -LiteralPath $skipFile) }

$lines = [System.IO.File]::ReadAllLines($LiveFile)
$base = Measure-Frames
if (-not $base) { throw 'no status lines in run.log: is this the diagnostics build, in the world, and the right log?' }
$start = $base
Write-Host ("start: {0:N1} ms/frame ({1:N1} fps), {2:N0} draws, {3:N0} dropped" -f $base.Ms, (1000 / $base.Ms), $base.Draws, $base.Dropped)

foreach ($c in $candidates) {
    $key = $c[0]; $on = $c[1]
    if ($crashed -contains $key) { Write-Host "$key : skipped (game died with it before)"; continue }
    $now = Get-Value $lines $key
    if ($key -eq 'diag_timers' -and -not ($lines -match '^\s*diag_timers\s*=')) { $now = '1' }
    $try = if ($now -eq $on) { if ($key -eq 'diag_timers') { '1' } else { '0' } } else { $on }

    [System.IO.File]::WriteAllLines($trial, [string[]](@($key) + $lines), $utf8)
    [System.IO.File]::WriteAllLines($LiveFile, (Set-Value $lines $key $try), $utf8)
    $result = Measure-Frames
    if (-not $result) {
        [System.IO.File]::WriteAllLines($LiveFile, $lines, $utf8)
        [System.IO.File]::WriteAllLines($trial, [string[]](@("dead:$key") + $lines), $utf8)
        Write-Host "$key=$try : game died or stopped logging. Restart it and run this again."
        return
    }

    $gain = 100 * ($base.Ms - $result.Ms) / $base.Ms
    $drawChange = 100 * [math]::Abs($result.Draws - $base.Draws) / [math]::Max($base.Draws, 1)
    $keep = $gain -ge $MinGain -and $drawChange -le $DrawTolerance -and $result.Dropped -le $base.Dropped * 1.1 + 5
    Write-Host ("{0}={1} : {2:N1} ms ({3:+0.0;-0.0}%), draws {4:N0}, dropped {5:N0} -> {6}" -f `
            $key, $try, $result.Ms, $gain, $result.Draws, $result.Dropped, $(if ($keep) { 'KEEP' } else { 'revert' }))
    if ($keep) {
        $lines = Set-Value $lines $key $try
        $base = $result
    }
    else {
        $lines = Set-Value $lines $key $now
        [System.IO.File]::WriteAllLines($LiveFile, $lines, $utf8)
    }
    Remove-Item -LiteralPath $trial
}

[System.IO.File]::WriteAllLines($LiveFile, $lines, $utf8)
Write-Host ''
Write-Host ("done: {0:N1} -> {1:N1} ms/frame ({2:N1} -> {3:N1} fps)" -f $start.Ms, $base.Ms, (1000 / $start.Ms), (1000 / $base.Ms))
Write-Host "Look at the picture. If it is wrong, restore: Copy-Item '$backup' '$LiveFile' -Force"
