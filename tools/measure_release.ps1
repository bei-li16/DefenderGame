# Run from a disposable clean checkout. The harness is injected into this
# checkout only for the duration of export, outside the shipping preset.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GodotConsole,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$Probe = (Join-Path $PSScriptRoot '..\tests\release_scenarios.gd'),
    [string]$ProjectPath = (Join-Path $PSScriptRoot '..')
)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath $ProjectPath).Path
$target = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $target) { throw 'Specify an unused directory for all generated files and portable saves.' }
New-Item -ItemType Directory -Path $target | Out-Null
$exe = Join-Path $target 'Measure.exe'
$cfg = Join-Path $project 'project.godot'
$scene = Join-Path $project 'performance_entry.tscn'
$scriptFile = Join-Path $project 'performance_entry.gd'
$uid = "$scriptFile.uid"
foreach ($file in @($scene, $scriptFile, $uid)) {
    if (Test-Path -LiteralPath $file) { throw "File exists: $file" }
}
$original = [IO.File]::ReadAllBytes($cfg)
try {
    Copy-Item -LiteralPath $Probe -Destination $scriptFile
    [IO.File]::WriteAllText($scene, @'
[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://performance_entry.gd" id="1"]
[node name="Performance" type="Node"]
script = ExtResource("1")
'@)
    $config = [IO.File]::ReadAllText($cfg)
    if (-not $config.Contains('run/main_scene="res://scenes/bootstrap.tscn"')) { throw 'Unexpected entry point' }
    [IO.File]::WriteAllText($cfg, $config.Replace('res://scenes/bootstrap.tscn','res://performance_entry.tscn'))
    & $GodotConsole --headless --path $project --import *> "$target\import.log"
    if ($LASTEXITCODE) { throw 'Import failed' }
    & $GodotConsole --headless --path $project --export-release 'Windows Desktop' $exe *> "$target\export.log"
    if ($LASTEXITCODE -or (Select-String -LiteralPath "$target\export.log" -Pattern 'SCRIPT ERROR|^ERROR:' -Quiet)) {
        throw "Export failed. Check $target\export.log"
    }
} finally {
    [IO.File]::WriteAllBytes($cfg, $original)
    foreach ($file in @($scene, $scriptFile, $uid)) {
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
    }
}

$phase = Join-Path $target 'phase'
[IO.File]::WriteAllText($phase, '')
$rows = [Collections.Generic.List[object]]::new()
$watch = [Diagnostics.Stopwatch]::StartNew()
# The viewport must be visible for timing, capture and window-state checks.
if (Get-Process -Name Measure,Stability -ErrorAction SilentlyContinue) {
    throw 'Another timing probe is running. Wait for it to finish before starting this measurement.'
}
$p = Start-Process -FilePath $exe -WorkingDirectory $target -ArgumentList ('--log-file "' + "$target\game.log" + '"') -PassThru
while (!$p.HasExited) {
    if ($watch.Elapsed.TotalSeconds -gt 140) {
        $p.Kill()
        throw 'Measurement timeout. Check game.log.'
    }
    $p.Refresh()
    try { $key = [IO.File]::ReadAllText($phase) } catch [IO.IOException] { $key = '' }
    if ($key) {
        $rows.Add([pscustomobject]@{
            key=$key; wall=$watch.Elapsed.TotalSeconds; cpu=$p.TotalProcessorTime.TotalSeconds
            cores=[Environment]::ProcessorCount; ws=$p.WorkingSet64; private=$p.PrivateMemorySize64
        })
    }
    Start-Sleep -Milliseconds 85
}
$rows | Export-Csv -LiteralPath "$target\process.csv"
if ($p.ExitCode -or !(Test-Path -LiteralPath "$target\frames.json") -or (Select-String -LiteralPath "$target\game.log" -Pattern 'SCRIPT ERROR|ERROR:' -Quiet)) {
    throw "Measurement failed. Check $target\game.log"
}
$frames = Get-Content -Raw -LiteralPath "$target\frames.json" | ConvertFrom-Json
if ($frames.Count -ne 21) { throw 'Incomplete benchmark' }

function Get-MedianMiB([long[]]$Bytes) {
    [Array]::Sort($Bytes)
    $middle = $Bytes.Length -shr 1
    if ($Bytes.Length % 2) { return $Bytes[$middle] / 1MB }
    return ($Bytes[$middle - 1] + $Bytes[$middle]) / 2.0 / 1MB
}

# Keep the zero-based round keys used by frames.json and process.csv. Compute
# each phase independently, so the three rounds retain their individual peaks.
if ($rows.Count -eq 0) { throw 'No process samples recorded' }
$byKey = $rows | Group-Object -Property key -AsHashTable -AsString
$seen = @{}
$metrics = foreach ($f in $frames) {
    $key = "$($f.round)-$($f.phase)"
    if ($key -cnotmatch '^[0-2]-(menu|normal|dense|spells|boss|pause|minimized)$' -or $seen.ContainsKey($key)) {
        throw "Unexpected or duplicate benchmark phase '$key'"
    }
    $seen[$key] = $true
    $mode = if ($f.phase -eq 'minimized') { 1 } else { 0 }
    if ($f.mode -ne $mode -or $f.vsync -ne 1 -or $f.window -ne '(1920, 1080)') {
        throw "Unexpected window state during $($f.round) $($f.phase)"
    }
    $samples = $byKey[$key]
    # Nominally 29 samples at 85 ms intervals over 2.5 seconds. Reject short
    # fragments instead of treating them as comparable full-phase CPU data.
    if ($null -eq $samples -or $samples.Count -lt 10) { throw "Insufficient process samples for $key" }
    $cores = $samples[0].cores
    $lastWall = -1.0
    $lastCpu = 0.0
    foreach ($sample in $samples) {
        if ($sample.key -cne $key -or $cores -lt 1 -or $sample.cores -ne $cores -or $sample.ws -le 0 -or $sample.private -le 0 -or
            $sample.wall -le $lastWall -or $sample.cpu -lt $lastCpu) {
            throw "Invalid process counters for $key"
        }
        $lastWall = $sample.wall
        $lastCpu = $sample.cpu
    }
    $wall = $lastWall - $samples[0].wall
    $cpu = $lastCpu - $samples[0].cpu
    if ($wall -lt 2.0) { throw "Incomplete process sampling interval for $key" }
    [pscustomobject]@{
        key=$key; round=$f.round; phase=$f.phase; samples=$samples.Count
        wallSeconds=$wall; cpuSeconds=$cpu; cores=$cores; cpuPercent=100.0 * $cpu / $wall / $cores
        workingSetMiB=Get-MedianMiB $samples.ws; privateMiB=Get-MedianMiB $samples.private
        fps=$f.fps; frame95=$f.frame95; frame99=$f.frame99; frameMax=$f.frameMax
        step95=$f.step95; ticks=$f.ticks; mode=$f.mode; window=$f.window; vsync=$f.vsync
        entryMs=$f.entryMs; warmupMax=$f.warmupMax; drawCalls=$f.drawCalls
    }
}
if ($byKey.Count -ne $metrics.Count) { throw 'Unmatched process samples' }
$metrics | Export-Csv -LiteralPath "$target\metrics.csv"
$frames | Format-Table round,phase,mode,window,fps,frame95,frame99,step95,nodes
