# Preview: .\tools\clean_builds.ps1
# Execute the same checked plan: .\tools\clean_builds.ps1 -Apply
# Only the repository's Builds directory is in scope. No wildcard deletion.
[CmdletBinding(SupportsShouldProcess)]
param([switch]$Apply)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
$repository = [IO.Directory]::GetParent($PSScriptRoot).FullName
$builds = Join-Path $repository 'Builds'
$plan = [Collections.Generic.List[object]]::new()
$releaseStreams = @{}
$notices = @('README.txt', 'GAME_LICENSE.txt', 'GODOT_COPYRIGHT.txt')
$zipPattern = '^Aegis-of-Ember-(\d+\.\d+\.\d+)-Windows-x64\.zip$'
$signatures = @{
    '.pck' = '47-44-50-43'             # GDPC
    '.png' = '89-50-4E-47-0D-0A-1A-0A'
    '.wav' = '52-49-46-46'             # RIFF
}

# Check every ancestor before traversing, and again immediately before removal.
# Resolve-Path alone does not detect NTFS junctions or hard-linked files.
function Assert-LocalPath([string]$Path) {
    $absolute = [IO.Path]::GetFullPath($Path)
    if ($absolute -ne $Path -or ($absolute -ne $builds -and
        !$absolute.StartsWith("$builds\", [StringComparison]::OrdinalIgnoreCase))) {
        throw "Outside Builds: $Path"
    }
    $current = [IO.Path]::GetPathRoot($absolute)
    foreach ($part in $absolute.Substring($current.Length).Split('\')) {
        $current = [IO.Path]::Combine($current, $part)
        $attributes = [IO.File]::GetAttributes($current)
        if (($attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (!($attributes -band [IO.FileAttributes]::Directory) -and (Get-Item -LiteralPath $current -Force).LinkType)) {
            throw "Linked path: $current"
        }
    }
}

function Get-StreamDigest([IO.Stream]$Stream) {
    $hash = (Get-FileHash -Algorithm SHA256 -InputStream $Stream).Hash
    if ($Stream.CanSeek) { $Stream.Position = 0 }
    return $hash
}

# Do not extract anything. An older version in a filename is insufficient proof.
function Assert-ReleaseArchive([IO.Stream]$Stream, [string]$Version, [switch]$Current) {
    $archive = [IO.Compression.ZipArchive]::new($Stream, [IO.Compression.ZipArchiveMode]::Read, $true)
    try {
        $expected = @('DefenderGame.exe') + $notices
        if ($archive.Entries.Count -ne $expected.Count) { throw 'Unexpected ZIP entry count' }
        foreach ($name in $expected) {
            $entry = $archive.GetEntry($name)
            if (!$entry -or $entry.Length -le 0) { throw "Missing ZIP entry: $name" }
            $content = $entry.Open()
            try {
                if ($Current) {
                    if ($entry.Length -ne $releaseStreams[$name].Length -or
                        (Get-StreamDigest $content) -ne $releaseHashes[$name]) {
                        throw "ZIP entry differs from Windows/$name"
                    }
                } elseif ($name -eq 'DefenderGame.exe') {
                    if ($content.ReadByte() -ne 77 -or $content.ReadByte() -ne 90) { throw 'Invalid MZ header' }
                }
            } finally { $content.Dispose() }
        }
        $readme = $archive.GetEntry('README.txt')
        if ($readme.Length -gt 256KB) { throw 'Unexpected README size' }
        $reader = [IO.StreamReader]::new($readme.Open())
        try {
            if ($reader.ReadLine() -notlike 'AEGIS OF EMBER / *' -or
                $reader.ReadLine() -cne "Version $Version-windows - Windows x86_64") {
                throw 'ZIP game or version mismatch'
            }
        } finally { $reader.Dispose() }
    } finally { $archive.Dispose() }
}

# Keep release files open read-only through the entire operation. A failed,
# incomplete or redirected manifest must never authorize removing an older ZIP.
function Assert-CurrentRelease {
    $manifestPath = Join-Path $builds 'latest-rebuild.json'
    Assert-LocalPath $manifestPath
    $releaseStreams.manifest = [IO.File]::OpenRead($manifestPath)
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($manifest.version -notmatch '^(\d+\.\d+\.\d+)-windows$') { throw 'Invalid release version' }
    $version = $Matches[1]
    $zipName = "Aegis-of-Ember-$version-Windows-x64.zip"
    if ($manifest.exePath -ne (Join-Path $builds 'Windows\DefenderGame.exe') -or
        $manifest.zipPath -ne (Join-Path $builds $zipName)) { throw 'Unexpected manifest paths' }
    foreach ($name in (@('DefenderGame.exe') + $notices + @($zipName))) {
        $path = if ($name -eq $zipName) { $manifest.zipPath } else { Join-Path $builds "Windows\$name" }
        Assert-LocalPath $path
        $releaseStreams[$name] = [IO.File]::OpenRead($path)
        $releaseHashes[$name] = Get-StreamDigest $releaseStreams[$name]
    }
    if ($releaseHashes['DefenderGame.exe'] -ne $manifest.exeSha256 -or
        $releaseHashes[$zipName] -ne $manifest.zipSha256) { throw 'Release SHA256 mismatch' }
    $exe = $releaseStreams['DefenderGame.exe']
    if ($exe.ReadByte() -ne 77 -or $exe.ReadByte() -ne 90) { throw 'Invalid release MZ header' }
    Assert-ReleaseArchive $releaseStreams[$zipName] $version -Current
    return [version]$version
}

# Exact relative output paths from the build and acceptance scripts. Nothing
# beneath Windows/, savedata/, custom folders or unrecognized runs is visited.
$boss = '(ember_warlord|frost_titan|storm_matron)'
$run = 'WindowsPackageProbe/[a-f0-9]{40}/[a-f0-9]{32}'
$logs = "(PackPreflight/IsolatedAppData|$run/AppData)/Godot/app_userdata/Aegis of Ember/logs"
$probeFiles = @(
    'RuntimeProbe/(stdout|stderr)\.log'
    'SaveCrashTest/writer\.(stdout|stderr)\.log'
    'ReleaseReadiness/release-readiness\.json'
    'PackPreflight/(DefenderGame-preflight\.pck|pack-startup\.log)'
    "$run/(exported-startup\.log|game/DefenderGame\.exe)"
    "$logs/(godot|session-\d+-\d+)\.log"
)
$reviews = @{
    'bolt-review' = '(forge-success|(basic|power|hurricane|phantom)_bow-full-rate-(720|1080)p)\.png'
    'castle-review' = '(battle|lava)\.png'
    'attack-research-review' = '((agility|attack)-(zh_CN|en_US)|poison-volley)\.png'
    'materials-review' = '(01-menu|02-weapons|03-bestiary|04-attacks|05-crowd|06-live-stage)\.png'
    'audio-review' = 'battle-mix\.wav'
    'creature-review' = "(minions-(walk|windup|attack|hurt|death)|$boss-(walk|windup|release|follow-through|death|wall-attack|wall-special(-720p)?)|frames/$boss/\d{4})\.png"
    'skill-interaction-review' = '(dropdown-(zh_CN|en_US)|cursor-(fire|ice|lightning)|dense-barrage-\d+)\.png'
    'weapon-selection-review' = '(bow-dropdown|research-equipped)\.png'
    'elemental-vfx-review' = '((fire|ice|lightning)-tier[123]-t\d{3}|mixed-100-enemies-(low|medium|high))\.png|(fire|ice|lightning)(_launch)?\.wav'
    'production-ui-review' = '(zh_CN|en_US)-(1280|1366|1920|2560)(-menu|_show_(stage_select|honors|save_data|settings|tutorial)|-research-(attack|magic|defense|weapons|utility)|-battle|-pause|-quick-settings|-victory|-defeat-save-error)\.png'
    'endless-stages-review' = '((stages-41-60|boss-50|stages-million)-(zh_CN|en_US)|stage-30-next)\.png'
    'endless-research-review' = '(zh_CN|en_US)-(strength|armageddon|ice_age|ragnarok|forge_phantom_bow|magic_tower)\.png'
    'fortress-art-review' = '(menu-tier3|research-nine-icons|fortress-(defenses-active|ordinary-ground|low|medium|high)|nine-icons-hud-48px-and-cooldown)\.png|(shot|wall|tower|moat|ambience)\.wav'
    'skill-chains-review' = '(magic-research|(fire_ball|meteor|armageddon|glacial_spike|frost_nova|ice_age|lightning_strike|thunder_storm|ragnarok)(-fall)?)\.png'
    'polish-review-20260922' = '((en_US|zh_CN)-(menu|research)|battle-vfx|battle-boss-lava|quick-settings|result)\.png|(menu|battle|boss)\.wav'
}
$probePattern = '^(' + ($probeFiles -join '|') + ')$'
$directoryPattern = '^(' + ($reviews.Keys -join '|') + "|RuntimeProbe|SaveCrashTest|ReleaseReadiness|PackPreflight|WindowsPackageProbe(/[a-f0-9]{40})?|$run(/game)?|creature-review/frames(/$boss)?|(PackPreflight/IsolatedAppData|$run/AppData)(/Godot(/app_userdata(/Aegis of Ember(/logs)?)?)?)?)$"

function Get-Candidate([IO.FileInfo]$File, [string]$Relative) {
    $parts = $Relative -split '/', 2
    $older = $Relative -match $zipPattern
    if ($older) {
        $version = $Matches[1]
        if ([version]$version -ge $latest) { return }
        $reason = "older Windows package $version"
    } elseif ($Relative -match $probePattern) {
        $reason = 'build probe output'
    } elseif ($reviews.ContainsKey($parts[0]) -and $parts[1] -match ('^(' + $reviews[$parts[0]] + ')$')) {
        $reason = 'acceptance capture'
    } else { return }

    Assert-LocalPath $File.FullName
    $stream = [IO.File]::Open($File.FullName, 'Open', 'Read', 'None')
    try {
        $digest = Get-StreamDigest $stream
        if ($older) { Assert-ReleaseArchive $stream $version }
        if ($File.Extension -eq '.exe' -and $digest -ne $releaseHashes['DefenderGame.exe']) { throw 'Unknown probe EXE' }
        $magic = $signatures[$File.Extension]
        if ($magic) {
            $header = [byte[]]::new($magic.Split('-').Length)
            if ($stream.Read($header, 0, $header.Length) -ne $header.Length -or
                [BitConverter]::ToString($header) -ne $magic) {
                throw 'Unknown file signature'
            }
        }
        return [pscustomobject]@{ Path=$File.FullName; Reason=$reason; Bytes=$stream.Length; Hash=$digest }
    } finally { $stream.Dispose() }
}

function Find-BuildOutputs([string]$Directory) {
    Assert-LocalPath $Directory
    $children = @(Get-ChildItem -LiteralPath $Directory -Force)
    if ($Directory -ne $builds -and $children.Name -contains 'savedata') { return $false }
    $emptyAfter = $true
    foreach ($item in $children) {
        $relative = $item.FullName.Substring($builds.Length + 1).Replace('\', '/')
        try {
            if ($item.PSIsContainer -and $relative -match $directoryPattern) {
                if (Find-BuildOutputs $item.FullName) { continue }
            } elseif (!$item.PSIsContainer) {
                $candidate = Get-Candidate $item $relative
                if ($candidate) {
                    $plan.Add($candidate)
                    continue
                }
            }
        } catch { Write-Warning "Kept $relative - $_" }
        $emptyAfter = $false
    }
    if ($emptyAfter -and $Directory -ne $builds) {
        $plan.Add([pscustomobject]@{Path=$Directory; Reason='empty output directory'; Bytes=0; Hash=$null})
    }
    return $emptyAfter
}

$releaseHashes = @{}
$removed = 0
$freed = 0L
$bytes = 0L
try {
    $latest = Assert-CurrentRelease
    [void](Find-BuildOutputs $builds)
    foreach ($entry in $plan) {
        Write-Host ("[PLAN] {0} | {1} bytes | {2}" -f $entry.Path, $entry.Bytes, $entry.Reason)
        $bytes += $entry.Bytes
    }
    Write-Host "[PLAN] kept v$latest | $($plan.Count) entries | $bytes bytes"
    if ($Apply -and $plan.Count -and $PSCmdlet.ShouldProcess($builds, "Remove $($plan.Count) listed entries")) {
        foreach ($entry in $plan) {
            try {
                Assert-LocalPath $entry.Path
                if ($entry.Hash) {
                    $stream = [IO.File]::Open($entry.Path, 'Open', 'Read', 'None')
                    try {
                        if ((Get-StreamDigest $stream) -ne $entry.Hash) { throw 'Changed after preview' }
                    } finally { $stream.Dispose() }
                    [IO.File]::Delete($entry.Path)
                } else {
                    [IO.Directory]::Delete($entry.Path, $false)
                }
                $removed++
                $freed += $entry.Bytes
            } catch { Write-Warning "Kept $($entry.Path) - $_" }
        }
    }
} finally {
    foreach ($stream in $releaseStreams.Values) { $stream.Dispose() }
}
[pscustomobject]@{ Planned=$plan.Count; PlannedBytes=$bytes; Removed=$removed; RemovedBytes=$freed }
