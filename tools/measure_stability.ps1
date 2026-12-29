# Windows Release scene-transition soak. The source project is never imported,
# edited or run. Use a new output directory outside the project for every run.
# Example: .\tools\measure_stability.ps1 -GodotConsole $godot -OutputDirectory $out -Cycles 3 -Seconds 15
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GodotConsole,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ProjectPath = (Join-Path $PSScriptRoot '..'),
    [ValidateRange(1, 100)][int]$Cycles = 3,
    [ValidateRange(5, 300)][int]$Seconds = 15
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $ProjectPath).Path
$out = [IO.Path]::GetFullPath($OutputDirectory)
if ((Test-Path -LiteralPath $out) -or $out.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose a new output directory outside the tested project.'
}
$project = Join-Path $out 'source'
$exe = Join-Path $out 'Stability.exe'
[void][IO.Directory]::CreateDirectory($project)
foreach ($name in @('src','scenes','content','Gamematerials','project.godot','export_presets.cfg','icon.png','icon.png.import','icon.ico')) {
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination $project -Recurse
}
foreach ($name in @('release_stability.gd','release_stability.gd.uid')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\tests\$name") -Destination $project
}
$path = Join-Path $project 'project.godot'
$config = [IO.File]::ReadAllText($path)
$app = 'GameApp="*res://src/autoload/game_app.gd"'
if (!$config.Contains($app) -or !$config.Contains('run/main_scene="res://scenes/bootstrap.tscn"')) {
    throw 'Unexpected startup configuration.'
}
[IO.File]::WriteAllText($path, $config.Replace($app, ($app + [Environment]::NewLine + 'StabilityProbe="*res://release_stability.gd"')))
& $GodotConsole --headless --path $project --import *> "$out\import.log"
$importExit = $LASTEXITCODE
$importLog = "$out\import.log"
$errorPattern = 'SCRIPT ERROR|^ERROR:|crash|FATAL'
# Some Windows cold imports finish both asset and editor setup, then return
# nonzero with no error output. Only retry that specific case. Keep both logs.
if ($importExit -and !(Select-String -LiteralPath $importLog -Pattern $errorPattern -Quiet) -and
    (Select-String -LiteralPath $importLog -SimpleMatch '[ DONE ] reimport' -Quiet) -and
    (Select-String -LiteralPath $importLog -SimpleMatch '[ DONE ] loading_editor_layout' -Quiet)) {
    Write-Warning "Completed cold import exited with code $importExit. Verifying the cache with one more import."
    $importLog = "$out\reimport.log"
    & $GodotConsole --headless --path $project --import *> $importLog
    $importExit = $LASTEXITCODE
}
if ($importExit -or (Select-String -LiteralPath $importLog -Pattern $errorPattern -Quiet)) {
    throw "Import failed ($importExit). Check $importLog"
}
& $GodotConsole --headless --path $project --export-release 'Windows Desktop' $exe *> "$out\export.log"
if ($LASTEXITCODE -or (Select-String -LiteralPath "$out\export.log" -Pattern 'SCRIPT ERROR|^ERROR:' -Quiet)) {
    throw "Export failed. Check $out\export.log"
}
if (Test-Path -LiteralPath "$out\savedata") { throw 'Refusing to reuse existing saves.' }
# Both performance probes need foreground focus. Check again after export,
# immediately before launch, so another timing run cannot be displaced.
if (Get-Process -Name Measure,Stability -ErrorAction SilentlyContinue) {
    throw 'A timing probe is already running. Wait for it to finish before starting another measurement.'
}
$options = @{ cycles=$Cycles; seconds=$Seconds }
[IO.File]::WriteAllText("$out\stability.json", ($options | ConvertTo-Json))
$phase = Join-Path $out 'phase'
[IO.File]::WriteAllText($phase, '')
$rows = [Collections.Generic.List[object]]::new()
$watch = [Diagnostics.Stopwatch]::StartNew()
# Real foreground rendering. Do not switch applications while the game is running.
$p = Start-Process -FilePath $exe -WorkingDirectory $out -ArgumentList ('--log-file "' + "$out\game.log" + '"') -PassThru
while (!$p.HasExited) {
    if ($watch.Elapsed.TotalSeconds -gt 90 + $Cycles * 4 * ($Seconds + 12)) {
        $p.Kill()
        throw "Measurement timeout. Check $out\game.log"
    }
    $p.Refresh()
    try { $key = [IO.File]::ReadAllText($phase) } catch [IO.IOException] { $key = '' }
    if ($key -and !$p.HasExited) {
        $rows.Add([pscustomobject]@{
            key=$key; wall=$watch.Elapsed.TotalSeconds; cpu=$p.TotalProcessorTime.TotalSeconds
            ws=$p.WorkingSet64; private=$p.PrivateMemorySize64
        })
    }
    # Menu windows are only one second. Leave headroom for scheduler jitter
    # without increasing polling during the longer battle measurements.
    if ($key -like '*-menu-*') {
        Start-Sleep -Milliseconds 35
    } else {
        Start-Sleep -Milliseconds 85
    }
}
$rows | Export-Csv -LiteralPath "$out\process.csv"
if ($p.ExitCode -or !(Test-Path -LiteralPath "$out\frames.json") -or (Select-String -LiteralPath "$out\game.log" -Pattern 'SCRIPT ERROR|ERROR:' -Quiet)) {
    throw "Stability run failed. Check $out\game.log"
}
function Get-MedianMiB([long[]]$Bytes) {
    [Array]::Sort($Bytes)
    $mid = $Bytes.Length -shr 1
    if ($Bytes.Length % 2) { return $Bytes[$mid] / 1MB }
    return ($Bytes[$mid - 1] + $Bytes[$mid]) / 2.0 / 1MB
}
$frames = Get-Content -Raw -LiteralPath "$out\frames.json" | ConvertFrom-Json
$byKey = $rows | Group-Object -Property key -AsHashTable -AsString
if ($frames.Count -ne 8 * $Cycles + 1 -or $byKey.Count -ne $frames.Count) { throw 'Incomplete run' }
$seen = @{}
$metrics = foreach ($f in $frames) {
    $samples = $byKey[$f.key]
    if ($seen.ContainsKey($f.key) -or $samples.Count -lt 3 -or $f.frames -lt 2) { throw "Invalid samples for $($f.key)" }
    $seen[$f.key] = $true
    $wall = $samples[-1].wall - $samples[0].wall
    if ($wall -lt 0.5 * $f.duration) { throw "Short process sampling for $($f.key)" }
    $cpu = ($samples[-1].cpu - $samples[0].cpu) / $wall
    [pscustomobject]@{
        key=$f.key; cycle=$f.cycle; phase=$f.phase; samples=$samples.Count; seconds=$f.duration
        cpuPercent=100 * $cpu / [Environment]::ProcessorCount; workingSetMiB=Get-MedianMiB $samples.ws
        privateMiB=Get-MedianMiB $samples.private; textureMiB=$f.textureBytes / 1MB
        # Official Release templates may disable the engine's static allocator counter.
        staticMiB=if ($f.staticBytes -gt 0) { $f.staticBytes / 1MB }
        resources=$f.resources; objects=$f.objects; nodes=$f.nodes; textures=$f.textures.Count; sheets=$f.sheets.Count
        windowConnections=$f.windowConnections
        entryMs=$f.entryMs; warmupMax=$f.warmupMax; fps=$f.fps; frames=$f.frames; frame95=$f.frame95; frame99=$f.frame99
        beforeIdle95=$f.beforeIdle95; prepare95=$f.prepare95; submit95=$f.submit95
        beforeIdle99=$f.beforeIdle99; prepare99=$f.prepare99; submit99=$f.submit99; step99=$f.step99
        frameMax=$f.frameMax; over33=$f.over33; ticks=$f.ticks; step95=$f.step95; stepMax=$f.stepMax; drawCalls=$f.drawCalls
        enemies=$f.enemies; arrows=$f.peakArrows; boss=$f.boss; specials=$f.specials; fire=$f.casts.fire
        ice=$f.casts.ice; lightning=$f.casts.lightning; actionFrames=$f.actionFrames; action95=$f.action95; actionMax=$f.actionMax
    }
}
$metrics | Export-Csv -LiteralPath "$out\metrics.csv"
$metrics | Format-Table key,fps,frame95,frameMax,over33,step95,workingSetMiB,privateMiB,nodes,resources
