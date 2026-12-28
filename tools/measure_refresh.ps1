# Use an imported, isolated project. Do not run other graphical tests or
# switch windows during measurement. No monitor or driver settings are changed.
# .\tools\measure_refresh.ps1 -GodotConsole $godot -OutputDirectory "$out\refresh"
# Optional -MobileGpuIndex 0,1 checks Vulkan/Mobile adapters. --gpu-index
# cannot select the production OpenGL device. Inspect actual names in the log.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GodotConsole,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ProjectPath = (Join-Path $PSScriptRoot '..'),
    [ValidateRange(0, 31)][int[]]$MobileGpuIndex = @()
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $ProjectPath).Path
$out = [IO.Path]::GetFullPath($OutputDirectory)
if ((Test-Path -LiteralPath $out) -or $out.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose a new output directory outside the project.'
}
if (!(Test-Path -LiteralPath "$source\tests\refresh_acceptance.gd") -or !(Test-Path -LiteralPath "$source\.godot\global_script_class_cache.cfg")) {
    throw 'Import the test project first.'
}
if (Get-Process -Name Measure,Stability -ErrorAction SilentlyContinue) {
    throw 'Wait for the other timing probe to finish.'
}
[void][IO.Directory]::CreateDirectory($out)

# A display output can be attached to a different GPU than the OpenGL
# renderer on a hybrid laptop. Do not infer the renderer from this list.
$adapters = @(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,
    CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate)
$monitors = @()
try {
    $monitors = @(foreach ($monitor in Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorListedSupportedSourceModes) {
        $modes = foreach ($mode in $monitor.MonitorSourceModes) {
            if ($mode.VerticalRefreshRateDenominator -gt 0) {
                $hz = [math]::Round($mode.VerticalRefreshRateNumerator / $mode.VerticalRefreshRateDenominator, 3)
                "$($mode.HorizontalActivePixels)x$($mode.VerticalActivePixels) @ $hz Hz"
            }
        }
        [pscustomobject]@{ model=$monitor.InstanceName.Split('\')[1]; reportedModes=@($modes | Sort-Object -Unique) }
    })
} catch {
    Write-Warning "Monitor mode list unavailable: $_"
}
@{ adapters=$adapters; monitors=$monitors } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$out\hardware.json" -Encoding utf8

function Invoke-RefreshCheck([string]$Name, [string[]]$Options, [string[]]$Fixture) {
    $log = Join-Path $out "$Name.log"
    if ($Options -notcontains '--headless') {
        $Fixture = @($Fixture[0], (Join-Path $out "$Name.png")) + @($Fixture | Select-Object -Skip 1)
    }
    & $GodotConsole --path $source @Options --script res://tests/refresh_acceptance.gd -- @Fixture *> $log
    $code = $LASTEXITCODE
    $lines = @(Get-Content -LiteralPath $log | Where-Object { $_ -match '^\[REFRESH\] ' })
    if ($code -or $lines.Count -ne 1 -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR|^ERROR:' -Quiet)) {
        throw "Refresh check failed. See $log"
    }
    $row = $lines[0].Substring(10) | ConvertFrom-Json
    if ($row.failures.Count -or !$row.event_hash) { throw "Missing successful sample in $log" }
    Write-Host $lines[0]
    return $row
}

$originalAppData = $env:APPDATA
try {
    $env:APPDATA = [IO.Directory]::CreateDirectory("$out\AppData").FullName
    $rows = @(foreach ($fps in 60,120,144) {
        Invoke-RefreshCheck "fixed-$fps" @('--headless','--fixed-fps',"$fps") @("$fps")
    })
    $first = Invoke-RefreshCheck 'window-0' @('--screen','0') @('0')
    $rows += $first
    for ($i = 1; $i -lt $first.screens; $i++) {
        $rows += Invoke-RefreshCheck "window-$i" @('--screen',"$i") @("$i")
    }
    # Check the application cap separately with window VSync explicitly off.
    $rows += Invoke-RefreshCheck 'window-unsynced' @('--screen','0') @('0','--vsync-off')
    $rows | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$out\refresh.json" -Encoding utf8
    if (@($rows.event_hash | Sort-Object -Unique).Count -ne 1) {
        throw "Combat events diverged across refresh scenarios. See $out\refresh.json"
    }
    Write-Output "[REFRESH PASS] $($first.screens) screen(s), VSync-off cap and three simulated rates. See $out\refresh.json"
    foreach ($index in $MobileGpuIndex) {
        $options = @('--screen','0','--rendering-method','mobile','--rendering-driver','vulkan','--gpu-index',"$index")
        $mobile = Invoke-RefreshCheck "mobile-$index" $options @('0','--mobile',"$index")
        if ($mobile.event_hash -ne $first.event_hash) {
            throw "Different combat events on Vulkan device $index"
        }
        $mobile | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$out\mobile-$index.json" -Encoding utf8
    }
} finally {
    $env:APPDATA = $originalAppData
}
