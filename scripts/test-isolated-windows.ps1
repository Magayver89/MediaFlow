#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Unit', 'Icon', 'Native', 'Publication')]
    [string] $Suite,
    [string] $EvidencePath,
    [string] $NamePattern
)

$ErrorActionPreference = 'Stop'
$flutter = (Get-Command flutter.bat -CommandType Application | Select-Object -First 1).Source
$realRoot = Join-Path $env:LOCALAPPDATA 'MediaFlow'
$tracked = @('appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm')
function Get-ProfileSnapshot([string] $Root) {
    foreach ($relative in $tracked) {
        $entry = Join-Path $Root $relative
        if (Test-Path -LiteralPath $entry -PathType Leaf) {
            $file = Get-Item -LiteralPath $entry
            "$relative=$($file.Length):$((Get-FileHash -LiteralPath $entry -Algorithm SHA256).Hash)"
        } else {
            "$relative=absent"
        }
    }
}

$original = @(Get-ProfileSnapshot $realRoot)
$root = Join-Path ([IO.Path]::GetTempPath()) ('mediaflow-test-' + [Guid]::NewGuid().ToString('N'))
$local = Join-Path $root 'local'
$roaming = Join-Path $root 'roaming'
$scratch = Join-Path $root 'temp'
$sentinels = Join-Path $local 'MediaFlow'
$null = New-Item -ItemType Directory -Path (Join-Path $sentinels 'data'), $roaming, $scratch
foreach ($relative in $tracked) {
    [IO.File]::WriteAllText((Join-Path $sentinels $relative), "sentinela mediaflow $Suite $relative")
}
$guard = @(Get-ProfileSnapshot $sentinels)

$names = @('LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'PUB_CACHE', 'MEDIAFLOW_P02_DART',
    'MEDIAFLOW_P04_PUBLICATION_FIXTURE', 'MEDIAFLOW_P07_RELEASE',
    'FLUTTER_SUPPRESS_ANALYTICS', 'DART_SUPPRESS_ANALYTICS')
$environment = @{}
foreach ($name in $names) {
    $environment[$name] = [Environment]::GetEnvironmentVariable($name)
}
$testExit = $null
try {
    if (!$env:PUB_CACHE) {
        $env:PUB_CACHE = Join-Path $env:LOCALAPPDATA 'Pub/Cache'
    }
    $env:LOCALAPPDATA = $local
    $env:APPDATA = $roaming
    $env:TEMP = $scratch
    $env:TMP = $scratch
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    $env:DART_SUPPRESS_ANALYTICS = 'true'
    $env:MEDIAFLOW_P02_DART = (Resolve-Path (Join-Path (Split-Path -Parent $flutter) 'cache/dart-sdk/bin/dart.exe')).Path
    switch ($Suite) {
        'Unit' { & $flutter test --no-pub --exclude-tags windows-publication --reporter expanded }
        'Icon' { & $flutter test --no-pub scripts/generate_windows_icon_test.dart --reporter expanded }
        'Native' {
            $release = Resolve-Path 'build/windows/x64/runner/Release/MediaFlow.exe' -ErrorAction SilentlyContinue
            if ($release) { $env:MEDIAFLOW_P07_RELEASE = $release.Path }
            $selection = if ($NamePattern) { @('--name', $NamePattern) } else { @() }
            & $flutter test --no-pub -d windows integration_test @selection
        }
        'Publication' {
            $worker = Join-Path $scratch 'publication-worker'
            & $env:MEDIAFLOW_P02_DART build cli --target test/fixtures/p04_publication_fixture.dart --output $worker
            if ($LASTEXITCODE -eq 0) {
                $env:MEDIAFLOW_P04_PUBLICATION_FIXTURE = Join-Path $worker 'bundle/bin/p04_publication_fixture.exe'
                & $flutter test --no-pub --reporter expanded test/execution/publication_interruptions_test.dart
            }
        }
    }
    $testExit = $LASTEXITCODE
} finally {
    foreach ($name in $names) {
        [Environment]::SetEnvironmentVariable($name, $environment[$name])
    }
    $actual = @(Get-ProfileSnapshot $realRoot)
    $isolated = @(Get-ProfileSnapshot $sentinels)
    $result = [ordered]@{
        suite = $Suite
        testExitCode = $testExit
        sentinelsChecked = $tracked.Count
        isolatedProfileUnchanged = ($null -eq (Compare-Object $guard $isolated))
        originalProfileUnchanged = ($null -eq (Compare-Object $original $actual))
    }
    $result | ConvertTo-Json
    if ($EvidencePath) {
        $result | ConvertTo-Json | Set-Content -LiteralPath $EvidencePath -Encoding utf8NoBOM
    }
    if (!$result.isolatedProfileUnchanged -or !$result.originalProfileUnchanged) {
        throw 'Alteração detectada nas sentinelas ou nos arquivos do perfil original.'
    }
}
exit $testExit
