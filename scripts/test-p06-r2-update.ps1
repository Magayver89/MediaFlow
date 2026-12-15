#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $EvidenceDirectory,
    [ValidatePattern('^[0-9A-Fa-f]{40}$')] [string] $Commit = (git rev-parse HEAD),
    [ValidateSet('A', 'B', 'C', 'D', 'E', 'F', 'H', 'I', 'J')] [string[]] $Scenario = @('A', 'B', 'C', 'D', 'E', 'F', 'H', 'I', 'J'),
    [switch] $ReuseFixtures
)

$ErrorActionPreference = 'Stop'
$repository = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$release = Join-Path $repository 'build/windows/x64/runner/Release'
$evidence = [IO.Path]::GetFullPath($EvidenceDirectory)
$null = New-Item -ItemType Directory -Path $evidence -Force
$fixtureRoot = Join-Path $evidence 'application-fixtures'
$original = Join-Path $fixtureRoot 'original'
$originalArchive = Join-Path $fixtureRoot 'original.zip'
$candidate = Join-Path $fixtureRoot 'candidate.zip'
$programs = Join-Path $fixtureRoot 'programs'
$flutter = (Get-Command flutter.bat -CommandType Application | Select-Object -First 1).Source
$dart = (Resolve-Path (Join-Path (Split-Path -Parent $flutter) 'cache/dart-sdk/bin/dart.exe')).Path
$sdkEngine = Join-Path (Split-Path -Parent $flutter) 'cache/artifacts/engine/windows-x64-release/flutter_windows.dll'

function Assert-Exit([string] $Operation) {
    if ($LASTEXITCODE -ne 0) { throw "$Operation falhou com código $LASTEXITCODE." }
}

function Get-Inventory {
    $installed = (Get-FileHash -LiteralPath (Join-Path $release 'flutter_windows.dll')).Hash
    if ($installed -ne (Get-FileHash -LiteralPath $sdkEngine).Hash) {
        throw 'O pacote de teste deve usar exatamente o motor Flutter x64 Release do SDK.'
    }
    & (Join-Path $PSScriptRoot 'get-windows-package-manifest.ps1') -PackageDirectory $release -Commit $Commit
}

function Build-Laboratory([string] $Name) {
    $output = Join-Path $programs $Name
    & $dart build cli --target "test/fixtures/$Name.dart" --output $output | Out-Host
    Assert-Exit "Compilação do laboratório $Name"
    (Resolve-Path (Join-Path $output "bundle/bin/$Name.exe")).Path
}

function Write-CandidateArchive([string] $Path, [string] $Version) {
    $inventory = Get-Inventory | ConvertFrom-Json
    $payload = @($inventory.files | ForEach-Object {
        @{ path = $_.path; bytes = $_.bytes; sha256 = $_.sha256.ToLowerInvariant() }
    })
    $document = @{
        format = 1
        project = 'Magayver89/MediaFlow'
        version = $Version
        architecture = 'windows-x64'
        schema = 14
        files = $payload
    } | ConvertTo-Json -Depth 6
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
        try {
            $manifest = $archive.CreateEntry('mediaflow-update.json').Open()
            try { $manifest.Write([Text.Encoding]::UTF8.GetBytes($document)) } finally { $manifest.Dispose() }
            foreach ($item in $payload) {
                $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $archive, (Join-Path $release $item.path), $item.path, [IO.Compression.CompressionLevel]::Optimal
                )
            }
        } finally { $archive.Dispose() }
    } finally { $stream.Dispose() }
}

function Read-Sentinels([string] $Root) {
    foreach ($name in 'appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm') {
        $path = Join-Path $Root $name
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            (Get-FileHash -LiteralPath $path).Hash
        } else { 'absent' }
    }
}

$environment = @{}
foreach ($name in 'PATH', 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'MEDIAFLOW_P06_R2_PROFILE', 'MEDIAFLOW_P06_R1_STARTUP_LOCAL') {
    $environment[$name] = [Environment]::GetEnvironmentVariable($name)
}
$realProfile = Join-Path $environment.LOCALAPPDATA 'MediaFlow'
$realBefore = @(Read-Sentinels $realProfile)
$guard = Join-Path ([IO.Path]::GetTempPath()) ('mediaflow-p06-r2-sentinelas-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path (Join-Path $guard 'data')
foreach ($name in 'appearance.txt', 'data/mediaflow.db', 'data/mediaflow.db-wal', 'data/mediaflow.db-shm') {
    [IO.File]::WriteAllText((Join-Path $guard $name), "sentinela de teste $name")
}
$guardBefore = @(Read-Sentinels $guard)
$results = [Collections.Generic.List[object]]::new()
$handoffExit = $null
$testTemp = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName
Push-Location -LiteralPath $repository
try {
    $interruptionProgram = Build-Laboratory 'p06_r2_interruption_lab'
    $operationalProgram = if (!$ReuseFixtures) { Build-Laboratory 'p06_r1_update_lab' }
    if (!$ReuseFixtures) {
        $null = New-Item -ItemType Directory -Path $original -Force
        $inventory = Get-Inventory
        $entries = ($inventory | ConvertFrom-Json).files
        $inventory | Set-Content -LiteralPath (Join-Path $original 'SHA256.json') -Encoding utf8
        foreach ($entry in $entries) {
            $target = Join-Path $original $entry.path
            $null = New-Item -ItemType Directory -Path (Split-Path $target) -Force
            Copy-Item -LiteralPath (Join-Path $release $entry.path) -Destination $target
        }
        Write-CandidateArchive $originalArchive '0.1.0'
        try {
            & $flutter build windows --release --no-pub --build-name=0.1.1
            Assert-Exit 'Build da candidata sintética'
            Write-CandidateArchive $candidate '0.1.1'
        } finally {
            & $flutter build windows --release --no-pub
            Assert-Exit 'Recomposição do Release regular'
        }
    }
    $env:PATH = "$original;$($environment.PATH)"
    $env:TEMP = $testTemp
    $env:TMP = $testTemp
    foreach ($point in $Scenario) {
        $profile = Join-Path $testTemp ('mediaflow-p06-r2-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        $roaming = Join-Path $profile 'roaming'
        $null = New-Item -ItemType Directory -Path $roaming
        $env:LOCALAPPDATA = $profile
        $env:APPDATA = $roaming
        $env:MEDIAFLOW_P06_R2_PROFILE = $profile
        $log = Join-Path $evidence "checkpoint-$point.log"
        & $interruptionProgram `
            $point (Join-Path $original 'MediaFlowProcessHost.exe') $candidate '0.1.1' (Join-Path $original 'MediaFlow.exe') *> $log
        $code = $LASTEXITCODE
        if ($code -eq 0) {
            $result = Get-Content -LiteralPath $log -Raw | ConvertFrom-Json
            $results.Add($result)
            Write-Output "$point passou ($($result.before) → $($result.after))."
        } else {
            $results.Add([ordered]@{ scenario = $point; result = 'FAIL'; exitCode = $code })
            Write-Output "$point falhou (código $code)."
            Get-Content -LiteralPath $log -TotalCount 3
        }
    }
    if (!$ReuseFixtures) {
        $profile = Join-Path $testTemp ('mediaflow-p06-r1-start-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        $roaming = Join-Path $profile 'roaming'
        $null = New-Item -ItemType Directory -Path $roaming
        $env:LOCALAPPDATA = $profile
        $env:APPDATA = $roaming
        $env:MEDIAFLOW_P06_R1_STARTUP_LOCAL = $profile
        $log = Join-Path $evidence 'operational-handoff.log'
        & $operationalProgram `
            (Join-Path $original 'MediaFlowProcessHost.exe') $originalArchive '0.1.0' $candidate '0.1.1' (Join-Path $original 'MediaFlow.exe') *> $log
        $handoffExit = $LASTEXITCODE
        if ($handoffExit -eq 0) { Get-Content -LiteralPath $log }
        else {
            Write-Output "O laboratório de abertura operacional falhou (código $handoffExit)."
            Get-Content -LiteralPath $log -TotalCount 3
        }
    }
} finally {
    Pop-Location
    foreach ($name in $environment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $environment[$name])
    }
    $summary = [ordered]@{
        scenarios = $results
        operationalHandoffExitCode = $handoffExit
        sentinelCount = 4
        originalProfileUnchanged = ($null -eq (Compare-Object $realBefore @(Read-Sentinels $realProfile)))
        isolatedSentinelsUnchanged = ($null -eq (Compare-Object $guardBefore @(Read-Sentinels $guard)))
    }
    $summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidence 'interruption-lab.json') -Encoding utf8
    if (!$summary.originalProfileUnchanged -or !$summary.isolatedSentinelsUnchanged) {
        throw 'As sentinelas do laboratório ou do perfil original mudaram.'
    }
}
if ($results.Count -ne $Scenario.Count -or @($results | Where-Object result -ne 'PASS').Count -or $handoffExit) {
    throw 'O laboratório de atualização tem cenários sem aprovação.'
}
