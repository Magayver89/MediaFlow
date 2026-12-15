#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $EvidenceDirectory,
    [ValidateSet('success', 'failure', 'interrupt')] [string[]] $Scenario = @('success', 'failure', 'interrupt'),
    [switch] $ReuseFixtures
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$fixture = Join-Path ([IO.Path]::GetFullPath($EvidenceDirectory)) 'schema-activation'
$null = New-Item -ItemType Directory -Path $fixture -Force
$original = Join-Path $fixture 'original'
$archive = Join-Path $fixture 'synthetic-schema16.zip'
$lab = Join-Path $fixture 'cli'
$checkout = Join-Path ([IO.Path]::GetTempPath()) ('mediaflow-p06-r2-candidate-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$flutter = (Get-Command flutter.bat -CommandType Application | Select-Object -First 1).Source
$dart = (Resolve-Path (Join-Path (Split-Path -Parent $flutter) 'cache/dart-sdk/bin/dart.exe')).Path
$engine = Join-Path (Split-Path -Parent $flutter) 'cache/artifacts/engine/windows-x64-release/flutter_windows.dll'
$commit = (git -C $repo rev-parse HEAD).Trim()

function Assert-Exit([string] $Operation) {
    if ($LASTEXITCODE -ne 0) { throw "$Operation falhou com código $LASTEXITCODE." }
}

function Copy-Inventory([string] $Release, [string] $Target) {
    if ((Get-FileHash (Join-Path $Release 'flutter_windows.dll')).Hash -ne (Get-FileHash $engine).Hash) {
        throw 'O laboratório exige a DLL do SDK Flutter Release.'
    }
    $json = & (Join-Path $PSScriptRoot 'get-windows-package-manifest.ps1') -PackageDirectory $Release -Commit $commit
    foreach ($entry in ($json | ConvertFrom-Json).files) {
        $member = Join-Path $Target $entry.path
        $null = New-Item -ItemType Directory -Path (Split-Path $member) -Force
        Copy-Item -LiteralPath (Join-Path $Release $entry.path) -Destination $member
    }
    $json
}

function Copy-FixtureSource {
    $files = git -C $repo ls-files --cached --others --exclude-standard -- lib assets windows pubspec.yaml pubspec.lock analysis_options.yaml
    foreach ($name in $files) {
        $target = Join-Path $checkout $name
        $null = New-Item -ItemType Directory -Path (Split-Path $target) -Force
        Copy-Item -LiteralPath (Join-Path $repo $name) -Destination $target
    }
    $ico = 'windows/runner/resources/app_icon.ico'
    $iconPath = Join-Path $checkout $ico
    $null = New-Item -ItemType Directory -Path (Split-Path $iconPath) -Force
    Copy-Item -LiteralPath (Join-Path $repo $ico) -Destination $iconPath
    $path = Join-Path $checkout 'lib/data/sqlite/schema.dart'
    $source = Get-Content -LiteralPath $path -Raw
    $end = $source.LastIndexOf('];', [StringComparison]::Ordinal)
    if ($end -lt 0 -or $source.Substring($end + 2).Trim().Length) {
        throw 'A lista de migrações da fixture não foi reconhecida.'
    }
    $migration = @'
  Migration(16, 'r2_fixture_not_for_distribution', r'''
CREATE TABLE r2_fixture_gate(value TEXT NOT NULL) STRICT;
INSERT INTO r2_fixture_gate(value)
SELECT CASE WHEN EXISTS(SELECT 1 FROM settings WHERE key='destination'
  AND value='C:\fixture-p06-r2-failure') THEN NULL ELSE 'compatível' END;
WITH RECURSIVE iterations(v) AS (
  SELECT 0 WHERE EXISTS(SELECT 1 FROM settings WHERE key='destination'
    AND value='C:\fixture-p06-r2-interrupt')
  UNION ALL SELECT v+1 FROM iterations WHERE v<1000000000
)
INSERT INTO r2_fixture_gate(value)
SELECT CAST(sum(v) AS TEXT) FROM iterations HAVING count(*)>0;
'''),
'@
    [IO.File]::WriteAllText($path, $source.Insert($end, "$migration`n"))
}

function New-SchemaFixture {
    $release = Join-Path $repo 'build/windows/x64/runner/Release'
    Copy-Inventory $release $original | Set-Content -LiteralPath (Join-Path $original 'SHA256.json') -Encoding utf8
    Copy-FixtureSource
    Push-Location -LiteralPath $checkout
    try {
        & $flutter pub get --enforce-lockfile
        Assert-Exit 'Dependências do checkout sintético'
        & $flutter build windows --release --no-pub --build-name=0.1.2
        Assert-Exit 'Build Windows com migração sintética'
    } finally { Pop-Location }

    $candidate = Join-Path $fixture ('zip-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    $releaseCopy = Join-Path $checkout 'build/windows/x64/runner/Release'
    $inventory = (Copy-Inventory $releaseCopy $candidate) | ConvertFrom-Json
    $manifest = @{
        format = 1
        project = 'Magayver89/MediaFlow'
        version = '0.1.2'
        architecture = 'windows-x64'
        schema = 16
        compatibleSourceSchemas = @(15)
        files = @($inventory.files | ForEach-Object {
            @{ path = $_.path; bytes = $_.bytes; sha256 = $_.sha256.ToLowerInvariant() }
        })
    }
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $candidate 'mediaflow-update.json') -Encoding utf8NoBOM
    Compress-Archive -LiteralPath (Get-ChildItem -LiteralPath $candidate -Force).FullName -DestinationPath $archive -Force
}

function Read-Sentinels([string] $Root) {
    foreach ($name in 'appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm') {
        $path = Join-Path $Root $name
        if (Test-Path -LiteralPath $path -PathType Leaf) { (Get-FileHash -LiteralPath $path).Hash }
        else { 'absent' }
    }
}

$environment = @{}
foreach ($name in 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'MEDIAFLOW_P06_R2_PROFILE') {
    $environment[$name] = [Environment]::GetEnvironmentVariable($name)
}
$real = Join-Path $environment.LOCALAPPDATA 'MediaFlow'
$before = @(Read-Sentinels $real)
$guard = Join-Path ([IO.Path]::GetTempPath()) ('mediaflow-p06-r2-sqlite-guard-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path (Join-Path $guard 'data')
foreach ($name in 'appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm') {
    [IO.File]::WriteAllText((Join-Path $guard $name), "sentinela $name")
}
$guardBefore = @(Read-Sentinels $guard)
$results = @()
$testTemp = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName
Push-Location -LiteralPath $repo
try {
    if (!$ReuseFixtures) { New-SchemaFixture }
    & $dart build cli --target test/fixtures/p06_r2_schema_activation_lab.dart --output $lab
    Assert-Exit 'Compilação do laboratório de ativação de esquema'
    $env:TEMP = $testTemp
    $env:TMP = $testTemp
    foreach ($item in $Scenario) {
        $profile = Join-Path $testTemp ('mediaflow-p06-r2-schema-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        $roaming = Join-Path $profile 'roaming'
        $null = New-Item -ItemType Directory -Path $roaming
        $env:LOCALAPPDATA = $profile
        $env:APPDATA = $roaming
        $env:MEDIAFLOW_P06_R2_PROFILE = $profile
        $log = Join-Path $fixture "$item.log"
        & (Join-Path $lab 'bundle/bin/p06_r2_schema_activation_lab.exe') `
            $item (Join-Path $original 'MediaFlowProcessHost.exe') $archive (Join-Path $original 'MediaFlow.exe') *> $log
        if ($LASTEXITCODE) { Get-Content -LiteralPath $log -TotalCount 3 }
        Assert-Exit "Ensaio de ativação $item"
        $results += Get-Content -LiteralPath $log -Raw | ConvertFrom-Json
    }
} finally {
    Pop-Location
    foreach ($name in $environment.Keys) { [Environment]::SetEnvironmentVariable($name, $environment[$name]) }
    $summary = @{
        scenarios = $results
        sentinelsChecked = 4
        isolatedProfileUnchanged = ($null -eq (Compare-Object $guardBefore @(Read-Sentinels $guard)))
        originalProfileUnchanged = ($null -eq (Compare-Object $before @(Read-Sentinels $real)))
    }
    $summary | ConvertTo-Json -Depth 8 | Tee-Object -FilePath (Join-Path $fixture 'results.json')
    if (!$summary.isolatedProfileUnchanged -or !$summary.originalProfileUnchanged) {
        throw 'As sentinelas mudaram durante o laboratório de atualização de esquema.'
    }
}
