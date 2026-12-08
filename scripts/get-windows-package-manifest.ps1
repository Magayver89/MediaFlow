#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $PackageDirectory,

    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{40}$')]
    [string] $Commit
)

$ErrorActionPreference = 'Stop'
$package = Get-Item -LiteralPath $PackageDirectory
if ($package -isnot [IO.DirectoryInfo]) {
    throw 'O caminho do pacote precisa apontar para um diretório.'
}

$requiredFiles = @(
    'MediaFlow.exe'
    'flutter_windows.dll'
    'data/app.so'
    'data/icudtl.dat'
    'data/flutter_assets/AssetManifest.bin'
)
foreach ($name in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $package.FullName $name) -PathType Leaf)) {
        throw "Arquivo obrigatório ausente no pacote Release: $name"
    }
}

$manifestPath = Join-Path $package.FullName 'SHA256.json'
$files = @(
    Get-ChildItem -LiteralPath $package.FullName -Recurse -File -Force |
        Where-Object { $_.FullName -ne $manifestPath } |
        Sort-Object FullName |
        ForEach-Object {
            [ordered]@{
                path = [IO.Path]::GetRelativePath($package.FullName, $_.FullName).Replace('\', '/')
                bytes = $_.Length
                sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
            }
        }
)

[ordered]@{
    algorithm = 'SHA-256'
    commit = $Commit.ToLowerInvariant()
    files = $files
} | ConvertTo-Json -Depth 4
