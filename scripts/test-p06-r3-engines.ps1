#Requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $EvidenceDirectory)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$hostExe = (Resolve-Path (Join-Path $repo 'build/windows/x64/runner/Release/MediaFlowProcessHost.exe')).Path
$flutter = (Get-Command flutter.bat -CommandType Application | Select-Object -First 1).Source
$dart = (Resolve-Path (Join-Path (Split-Path -Parent $flutter) 'cache/dart-sdk/bin/dart.exe')).Path
$output = [IO.Path]::GetFullPath($EvidenceDirectory)
$null = New-Item -ItemType Directory -Path $output -Force
$tempRoot = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName
$fixture = Join-Path $tempRoot ('mediaflow-p06-r3-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$roaming = Join-Path $fixture 'roaming'
$sentinelRoot = Join-Path $fixture 'MediaFlow'
$null = New-Item -ItemType Directory -Path $roaming,(Join-Path $sentinelRoot 'data')
$tracked = 'appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm'
foreach ($name in $tracked) {
    [IO.File]::WriteAllText((Join-Path $sentinelRoot $name), "sentinela R3 $name")
}

function Read-Snapshot([string] $Location) {
    foreach ($name in $tracked) {
        $entry = Join-Path $Location $name
        if (Test-Path -LiteralPath $entry -PathType Leaf) { "$name=$((Get-FileHash -LiteralPath $entry).Hash)" }
        else { "$name=absent" }
    }
}

$originalRoot = Join-Path $env:LOCALAPPDATA 'MediaFlow'
$original = @(Read-Snapshot $originalRoot)
$isolated = @(Read-Snapshot $sentinelRoot)
$saved = @{}
foreach ($name in 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'MEDIAFLOW_P06_R3_PROFILE') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
$suite = Join-Path $output 'engine-cli'
$code = $null
$lines = @()
Push-Location -LiteralPath $repo
try {
    & $dart build cli --target test/fixtures/p06_r3_engine_interruption_lab.dart --output $suite | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao compilar laboratório de motores.' }
    $env:TEMP = $tempRoot
    $env:TMP = $tempRoot
    $env:LOCALAPPDATA = $fixture
    $env:APPDATA = $roaming
    $env:MEDIAFLOW_P06_R3_PROFILE = $fixture
    $lines = @(& (Join-Path $suite 'bundle/bin/p06_r3_engine_interruption_lab.exe') $hostExe)
    $code = $LASTEXITCODE
} finally {
    Pop-Location
    foreach ($name in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($name, $saved[$name])
    }
    $result = [ordered]@{
        cases = @($lines | ForEach-Object { $_ | ConvertFrom-Json })
        exitCode = $code
        sentinelsChecked = $tracked.Count
        originalProfileUnchanged = ($null -eq (Compare-Object $original @(Read-Snapshot $originalRoot)))
        isolatedProfileUnchanged = ($null -eq (Compare-Object $isolated @(Read-Snapshot $sentinelRoot)))
    }
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $output 'engines-native.json') -Encoding utf8NoBOM
    $result | ConvertTo-Json -Depth 8
    if (!$result.originalProfileUnchanged -or !$result.isolatedProfileUnchanged) {
        throw 'As sentinelas divergiram durante o laboratório.'
    }
}
if ($code -ne 0 -or $result.cases.Count -ne 9) { throw 'A matriz de interrupções dos motores ficou incompleta.' }
