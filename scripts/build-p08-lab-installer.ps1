#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $PackageRoot,
    [Parameter(Mandatory)] [string] $Compiler
)

$ErrorActionPreference = 'Stop'
$compilerPath = (Get-Item -LiteralPath $Compiler).FullName
$compilerDigest = 'E0F9F1DC32032650C6629F6DEE41EB6D20BA140E4E3C07C25D8A24F9BA781644'
if ((Get-FileHash -LiteralPath $compilerPath).Hash -ne $compilerDigest) {
    throw 'O compilador diverge do ISCC x64 verificado do Inno Setup 7.1.1.'
}
$root = (Get-Item -LiteralPath $PackageRoot).FullName
$payload = Join-Path $root 'payload'
$distribution = Join-Path $root 'distribution'
$setup = Join-Path $distribution 'MediaFlow-Setup-1.0.0-x64.exe'
if (Test-Path -LiteralPath $setup) { throw 'Prepare um conjunto novo para compilar o instalador.' }
$definition = Join-Path (Split-Path -Parent $PSScriptRoot) 'windows/installer/p08-lab.iss'
& $compilerPath /Qp "/DPackageDirectory=$payload" "/DDistributionDirectory=$distribution" $definition
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $setup -PathType Leaf)) {
    throw 'Falha ao compilar o instalador de laboratório.'
}

$checksum = Join-Path $distribution 'SHA256SUMS.txt'
Get-ChildItem -LiteralPath $distribution -File | Where-Object Name -ne 'SHA256SUMS.txt' |
    Sort-Object Name | ForEach-Object {
        '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant(), $_.Name
    } | Set-Content -LiteralPath $checksum -Encoding ascii
