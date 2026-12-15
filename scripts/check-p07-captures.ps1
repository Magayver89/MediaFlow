#Requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Directory)

$ErrorActionPreference = 'Stop'
$states = @(
    'inicio-monitor-desligado','atalho-link','link-detectado','link-ignorado',
    'rascunho-preservado','varios-links','duracao-parcial','fila-ativa',
    'confirmar-saida','fila-pausada','fila-bloqueada','bandeja-fixture',
    'notificacao-fixture','downloads','preferencias-monitor-ligado',
    'preferencias-monitor-desligado'
)
$expected = @(
    foreach ($size in '1024x768','1280x720','1920x1080') {
        foreach ($theme in 'light','dark','system') {
            foreach ($state in $states) { "$size-p07-$theme-$state.png" }
        }
    }
)
$files = @(Get-ChildItem -File -Force -LiteralPath $Directory |
    Where-Object Name -ne 'SHA256.json' | Sort-Object Name)
if (Compare-Object $expected $files.Name -CaseSensitive) {
    throw 'A saída diverge do inventário de widgets sintéticos da P07.'
}
$inventory = @(
    foreach ($file in $files) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'A captura deve ser um arquivo produzido pelo teste.'
        }
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        if ($bytes.Length -lt 45 -or
            [Convert]::ToHexString($bytes[0..7]) -ne '89504E470D0A1A0A' -or
            [Text.Encoding]::ASCII.GetString($bytes, 12, 4) -ne 'IHDR') {
            throw 'A captura deve ser PNG.'
        }
        $width = [BitConverter]::ToUInt32([byte[]]$bytes[19..16], 0)
        $height = [BitConverter]::ToUInt32([byte[]]$bytes[23..20], 0)
        if (!$file.Name.StartsWith("${width}x${height}-", [StringComparison]::Ordinal)) {
            throw 'Dimensões da captura divergem da resolução declarada.'
        }
        $offset = 8
        $closed = $false
        $hasImage = $false
        while ($offset + 12 -le $bytes.Length) {
            $size = [BitConverter]::ToUInt32([byte[]]$bytes[($offset + 3)..$offset], 0)
            $kind = [Text.Encoding]::ASCII.GetString($bytes, $offset + 4, 4)
            if ($kind -notin 'IHDR','sRGB','sBIT','pHYs','gAMA','cHRM','IDAT','IEND' -or
                $size -gt $bytes.Length - $offset - 12) {
                throw 'A captura contém bloco inválido ou metadado não permitido.'
            }
            $offset += $size + 12
            if ($kind -eq 'IDAT') { $hasImage = $true }
            if ($kind -eq 'IEND') {
                $closed = $size -eq 0 -and $offset -eq $bytes.Length
                break
            }
        }
        if (!$closed -or !$hasImage) { throw 'Estrutura PNG incompleta.' }
        [ordered]@{
            path = $file.Name
            width = $width
            height = $height
            bytes = $file.Length
            sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash
        }
    }
)
[ordered]@{
    algorithm = 'SHA-256'
    origin = 'RenderRepaintBoundary / dados sintéticos'
    files = $inventory
} | ConvertTo-Json -Depth 4 |
    Set-Content -LiteralPath (Join-Path $Directory 'SHA256.json') -Encoding utf8NoBOM
Write-Output "$($files.Count) capturas sintéticas da P07 verificadas."
