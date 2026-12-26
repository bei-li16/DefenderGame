# No Godot, player data, or actual Builds/ files are used.
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$id = 'DefenderGame-clean-' + [Guid]::NewGuid().ToString('N')
$fixture = Join-Path $root $id
$builds = Join-Path $fixture 'Builds'
$cleaner = Join-Path $fixture 'tools\clean_builds.ps1'
$manifestPath = Join-Path $builds 'latest-rebuild.json'
$junction = Join-Path $builds 'SaveCrashTest'
$assertions = 0
$lock = $null

function Assert-Test([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw "Failed: $Message" }
    $script:assertions++
}

function New-FixtureFile([string]$Relative, [string]$Contents = 'fixture') {
    $path = Join-Path $builds $Relative
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    [IO.File]::WriteAllText($path, $Contents)
}

function New-FixtureArchive([string]$Version, [string]$Title = 'AEGIS OF EMBER / Fixture') {
    $path = Join-Path $builds "Aegis-of-Ember-$Version-Windows-x64.zip"
    New-FixtureFile 'Windows\README.txt' ($Title + [Environment]::NewLine + "Version $Version-windows - Windows x86_64")
    $inputs = foreach ($file in @('DefenderGame.exe','README.txt','GAME_LICENSE.txt','GODOT_COPYRIGHT.txt')) {
        Join-Path $builds "Windows\$file"
    }
    Compress-Archive -LiteralPath $inputs -DestinationPath $path
    return $path
}

function Assert-Rejected([string]$Label) {
    $rejected = $false
    try { $null = & $cleaner -Apply } catch { $rejected = $true }
    Assert-Test $rejected "$Label must abort"
    Assert-Test ((Test-Path -LiteralPath $oldZip) -and (Test-Path -LiteralPath $probe)) "$Label must leave candidates intact"
}

if (Test-Path -LiteralPath $fixture) { throw 'Fixture already exists' }
[void](New-Item -ItemType Directory -Path $fixture)
try {
    [void][IO.Directory]::CreateDirectory((Join-Path $fixture 'tools'))
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\tools\clean_builds.ps1') -Destination $cleaner
    New-FixtureFile 'Windows\DefenderGame.exe' 'MZ-test'
    New-FixtureFile 'Windows\GAME_LICENSE.txt'
    New-FixtureFile 'Windows\GODOT_COPYRIGHT.txt'
    $oldZip = New-FixtureArchive '1.8.9'
    $foreignZip = New-FixtureArchive '1.8.8' 'OTHER GAME / Fixture'
    $newerZip = New-FixtureArchive '1.8.11'
    $zip = New-FixtureArchive '1.8.10'
    $exe = Join-Path $builds 'Windows\DefenderGame.exe'
    $manifest = @{
        version='1.8.10-windows'; exePath=$exe; zipPath=$zip
        exeSha256=(Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
        zipSha256=(Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant()
    }
    $run = 'WindowsPackageProbe\' + ('a' * 40) + '\' + ('b' * 32)
    $withSave = 'WindowsPackageProbe\' + ('a' * 40) + '\' + ('c' * 32)
    $preserved = @(
        '.gdignore', 'SHA256SUMS.txt', 'Windows\savedata\slot_1.json', 'Windows\savedata\slot_1.json.bak',
        'Windows\savedata\settings.json.tmp', 'Windows\savedata\stdout.log', 'Windows\DefenderGame.exe~RF.tmp',
        'Other\RuntimeProbe\stdout.log', 'Other\DefenderGame.exe', 'Other\writer.stderr.log', 'notes.log',
        'RuntimeProbe\notes.log', 'PackPreflight\DefenderGame-preflight.pck', 'bolt-review\mine.png',
        'Aegis-of-Ember-1.7.1-Windows-x64.zip', 'ReleaseReadiness\savedata\slot_1.json',
        'ReleaseReadiness\release-readiness.json', "$withSave\game\savedata\settings.json",
        'bolt-review\phantom_bow-full-rate-720p.png'
    )
    foreach ($path in $preserved) { New-FixtureFile $path }
    [void](New-Item -ItemType Junction -Path $junction -Target (Join-Path $builds 'Other'))
    [void](New-Item -ItemType HardLink -Path (Join-Path $builds 'PackPreflight\pack-startup.log') -Target (Join-Path $builds 'notes.log'))
    New-FixtureFile "$run\game\DefenderGame.exe" 'MZ-test'
    New-FixtureFile "$withSave\game\DefenderGame.exe" 'MZ-test'
    [IO.File]::WriteAllBytes((Join-Path $builds 'bolt-review\forge-success.png'), [byte[]](137,80,78,71,13,10,26,10))
    New-FixtureFile 'RuntimeProbe\stdout.log'
    New-FixtureFile 'RuntimeProbe\stderr.log'
    $probe = Join-Path $builds 'RuntimeProbe\stdout.log'
    $locked = Join-Path $builds 'RuntimeProbe\stderr.log'
    $lock = [IO.File]::Open($locked, 'Open', 'Read', 'None')

    Assert-Rejected 'missing manifest'
    New-FixtureFile 'latest-rebuild.json' '{"version":'
    Assert-Rejected 'interrupted manifest save'
    foreach ($field in @('exeSha256','zipSha256','exePath','zipPath')) {
        $bad = $manifest.Clone()
        $bad[$field] = if ($field -like '*Path') { Join-Path $fixture 'Other\DefenderGame.exe' } else { '0' * 64 }
        New-FixtureFile 'latest-rebuild.json' ($bad | ConvertTo-Json)
        Assert-Rejected "invalid $field"
    }
    New-FixtureFile 'latest-rebuild.json' ($manifest | ConvertTo-Json)
    New-FixtureFile 'Windows\GAME_LICENSE.txt' 'mismatch'
    Assert-Rejected 'different notice in archive'
    New-FixtureFile 'Windows\GAME_LICENSE.txt'

    $preview = & $cleaner
    $expectedBytes = (Get-Item -LiteralPath $oldZip).Length + 8 + 'fixture'.Length + 'MZ-test'.Length
    Assert-Test ($preview.Planned -eq 6 -and $preview.PlannedBytes -eq $expectedBytes) 'preview enumerates exact paths and sizes'
    Assert-Test ($preview.Removed -eq 0 -and (Test-Path -LiteralPath $oldZip) -and (Test-Path -LiteralPath $probe)) 'default is read-only'
    $whatIf = & $cleaner -Apply -WhatIf
    Assert-Test ($whatIf.Removed -eq 0 -and (Test-Path -LiteralPath $oldZip)) 'WhatIf is read-only'
    $result = & $cleaner -Apply
    Assert-Test ($result.Removed -eq 6 -and $result.RemovedBytes -eq $expectedBytes) 'apply matches preview'
    Assert-Test (!(Test-Path -LiteralPath (Join-Path $builds $run))) 'verified duplicate and empty run directories removed'
    Assert-Test ([IO.File]::ReadAllText((Join-Path $builds "$withSave\game\DefenderGame.exe")) -eq 'MZ-test') 'portable directory with saves retained'
    Assert-Test (!(Test-Path -LiteralPath $oldZip) -and !(Test-Path -LiteralPath $probe)) 'only older valid ZIP and generated output removed'
    Assert-Test ((Test-Path -LiteralPath $locked) -and (Test-Path -LiteralPath $foreignZip) -and (Test-Path -LiteralPath $newerZip)) 'locked, foreign and newer files retained'
    $lock.Dispose()
    $lock = $null
    $retry = & $cleaner -Apply
    Assert-Test ($retry.Removed -eq 1 -and !(Test-Path -LiteralPath $locked)) 'retry after unlock'
    $again = & $cleaner -Apply
    Assert-Test ($again.Planned -eq 0 -and $again.RemovedBytes -eq 0) 'idempotence'
    foreach ($path in $preserved + @('SaveCrashTest\writer.stderr.log','PackPreflight\pack-startup.log')) {
        Assert-Test ([IO.File]::ReadAllText((Join-Path $builds $path)) -eq 'fixture') "preserved $path"
    }
    Assert-Test ((Get-FileHash -LiteralPath $exe).Hash -eq $manifest.exeSha256 -and
        (Get-FileHash -LiteralPath $zip).Hash -eq $manifest.zipSha256 -and
        (Test-Path -LiteralPath $manifestPath)) 'current release retained'
} finally {
    if ($lock) { $lock.Dispose() }
    $resolved = (Get-Item -LiteralPath $fixture -Force)
    if ($resolved.FullName -ne (Join-Path $root $id) -or $resolved.LinkType -or
        ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Refusing unsafe teardown' }
    if (Test-Path -LiteralPath $junction) {
        if ((Get-Item -LiteralPath $junction -Force).LinkType -ne 'Junction') { throw 'Unexpected fixture path' }
        [IO.Directory]::Delete($junction, $false)
    }
    Remove-Item -LiteralPath $resolved.FullName -Recurse -Force
}
Assert-Test (!(Test-Path -LiteralPath $fixture)) 'fixture removed'
Write-Output "[CLEAN BUILDS] PASS: $assertions checks"
