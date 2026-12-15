#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ReleaseDirectory,
    [Parameter(Mandatory)] [string] $OutputDirectory,
    [Parameter(Mandatory)] [ValidatePattern('^[a-f0-9]{40}$')] [string] $Commit
)

$ErrorActionPreference = 'Stop'
$release = Get-Item -LiteralPath $ReleaseDirectory
if (Test-Path -LiteralPath $OutputDirectory) {
    throw 'Escolha um novo diretório para a candidata.'
}
$output = New-Item -ItemType Directory -Path $OutputDirectory
$payload = New-Item -ItemType Directory -Path (Join-Path $output 'payload')
$distribution = New-Item -ItemType Directory -Path (Join-Path $output 'distribution')
$root = Split-Path -Parent $PSScriptRoot
$version = '1.0.0'

$expectedRoots = 'MediaFlow.exe', 'MediaFlowProcessHost.exe', 'flutter_windows.dll', 'sqlite3.dll', 'data'
$ignored = 'native_assets.json', 'SHA256.json'
$expectedFiles = @(
    'MediaFlow.exe', 'MediaFlowProcessHost.exe', 'flutter_windows.dll', 'sqlite3.dll',
    'data/app.so', 'data/icudtl.dat',
    'data/flutter_assets/AssetManifest.bin', 'data/flutter_assets/FontManifest.json',
    'data/flutter_assets/NativeAssetsManifest.json', 'data/flutter_assets/NOTICES.Z',
    'data/flutter_assets/assets/logos/mediaflow.svg',
    'data/flutter_assets/fonts/MaterialIcons-Regular.otf',
    'data/flutter_assets/packages/material_ui/shaders/ink_sparkle.frag',
    'data/flutter_assets/shaders/ink_sparkle.frag',
    'data/flutter_assets/shaders/stretch_effect.frag'
)
if ($release.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'A origem do Release deve ser um diretório físico.'
}
foreach ($item in Get-ChildItem -LiteralPath $release.FullName -Force) {
    if ($item.Name -notin ($expectedRoots + $ignored)) {
        throw 'A raiz do Release contém um arquivo não inventariado.'
    }
}
foreach ($item in Get-ChildItem -LiteralPath $release.FullName -Recurse -Force) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'A origem do Release contém um ponto de reanálise.'
    }
    if ($item.PSIsContainer) { continue }
    $relative = [IO.Path]::GetRelativePath($release.FullName, $item.FullName).Replace('\', '/')
    if ($relative -in $ignored) { continue }
    if ($relative -cnotin $expectedFiles) {
        throw 'O Release contém um membro inesperado. Revise o inventário antes de empacotar.'
    }
    $target = Join-Path $payload.FullName $relative
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
    [IO.File]::Copy($item.FullName, $target)
}
foreach ($relative in $expectedFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $payload.FullName $relative) -PathType Leaf)) {
        throw 'Falta um membro obrigatório no Release.'
    }
}

foreach ($name in 'MediaFlow.exe', 'MediaFlowProcessHost.exe', 'flutter_windows.dll', 'sqlite3.dll') {
    $file = Join-Path $payload.FullName $name
    $bytes = [IO.File]::ReadAllBytes($file)
    $header = [BitConverter]::ToInt32($bytes, 0x3c)
    if ([BitConverter]::ToUInt16($bytes, 0) -ne 0x5a4d -or
        $header -lt 0 -or $header -gt $bytes.Length - 6 -or
        [BitConverter]::ToUInt32($bytes, $header) -ne 0x4550 -or
        [BitConverter]::ToUInt16($bytes, $header + 4) -ne 0x8664) {
        throw 'Esperava um cabeçalho PE Windows x64.'
    }
}
$app = Get-Item -LiteralPath (Join-Path $payload.FullName 'MediaFlow.exe')
if ($app.VersionInfo.ProductName -ne 'MediaFlow' -or
    $app.VersionInfo.ProductVersion -notmatch '^1\.0\.0(?:[.+]1)?$') {
    throw 'O executável precisa ser compilado com a versão 1.0.0.'
}

$assetNotices = Join-Path $payload.FullName 'data/flutter_assets/NOTICES.Z'
$notice = Join-Path $payload.FullName 'THIRD-PARTY-NOTICES.txt'
$stream = [IO.File]::OpenRead($assetNotices)
try {
    $signature = $stream.ReadByte() * 256 + $stream.ReadByte()
    $stream.Position = 0
    $decoded = if ($signature -eq 0x1f8b) {
        [IO.Compression.GZipStream]::new($stream, [IO.Compression.CompressionMode]::Decompress)
    } else {
        [IO.Compression.ZLibStream]::new($stream, [IO.Compression.CompressionMode]::Decompress)
    }
    $outputNotices = [IO.File]::Open($notice, [IO.FileMode]::CreateNew)
    try { $decoded.CopyTo($outputNotices) }
    finally { $outputNotices.Dispose(); $decoded.Dispose() }
} finally { $stream.Dispose() }

$installedManifest = Join-Path $payload.FullName 'SHA256.json'
$inventory = & "$PSScriptRoot/get-windows-package-manifest.ps1" -PackageDirectory $payload.FullName -Commit $Commit
$inventory | Set-Content -LiteralPath $installedManifest -Encoding utf8NoBOM
$inventory = $inventory | ConvertFrom-Json
$manifestEntry = [ordered]@{
    path = 'SHA256.json'
    bytes = (Get-Item -LiteralPath $installedManifest).Length
    sha256 = (Get-FileHash -LiteralPath $installedManifest).Hash.ToLowerInvariant()
}
$files = @($inventory.files | ForEach-Object {
    [ordered]@{ path = $_.path; bytes = $_.bytes; sha256 = $_.sha256.ToLowerInvariant() }
}) + @($manifestEntry)
$updateManifest = Join-Path $payload.FullName 'mediaflow-update.json'
[ordered]@{
    format = 1
    project = 'Magayver89/MediaFlow'
    version = $version
    architecture = 'windows-x64'
    schema = 15
    files = $files
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $updateManifest -Encoding utf8NoBOM

$zip = Join-Path $distribution.FullName 'MediaFlow-Windows-x64.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($payload.FullName, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
Copy-Item -LiteralPath $installedManifest, $updateManifest, $notice -Destination $distribution.FullName
Copy-Item -LiteralPath (Join-Path $root 'docs/distribution/RELEASE-NOTES.md') -Destination $distribution.FullName
Get-ChildItem -LiteralPath $distribution.FullName -File | Sort-Object Name | ForEach-Object {
    '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant(), $_.Name
} | Set-Content -LiteralPath (Join-Path $distribution 'SHA256SUMS.txt') -Encoding ascii

Write-Output $distribution.FullName
