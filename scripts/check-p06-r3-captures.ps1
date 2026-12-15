#Requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Directory)

$ErrorActionPreference = 'Stop'
$themes = 'light','dark','system'
$sizes = '1024x768','1280x720','1920x1080'
$states = @(
    'preparacao','pacote-validado','aguardando-fechamento','saude-preliminar',
    'abertura-provisoria','evolucao-sqlite','falha-operacional','confirmada',
    'rollback-disponivel','rollback-em-verificacao','rollback-aguardando-fechamento',
    'rollback-abertura-provisoria','rollback-concluido','recuperacao-pendente',
    'fila-ativa','atualizacao-disponivel','progresso-transferencia','esquema-incompativel',
    'perfil-ocupado','publicacao-incerta','restauracao-manual','restauracao-confirmada',
    'outra-janela','falha-saude','abertura-recusada'
)
$expected = @(
    foreach ($size in $sizes) {
        foreach ($theme in $themes) {
            "$size-p06-acesso-$theme.png"
            foreach ($state in $states) { "$size-p06-r3-$theme-$state.png" }
        }
    }
    foreach ($state in 'arquivo-autorizado','logs-sanitizados','logs-vazios-filtrados',
        'logs-filtrados','sem-release-oficial','atualizacao-disponivel-fixture') {
        "1920x1080-p06-$state.png"
    }
    foreach ($state in 'inicio-preservado','downloads-preservado','firefox-autorizado',
        'teste-acesso-andamento','teste-acesso-sucesso','teste-acesso-falha',
        'identidade-firefox-divergente','desconexao','diagnostico','exportacao-sanitizada',
        'progresso-atualizacao','pacote-recusado') {
        "1280x720-p06-r2-$state.png"
    }
)
$files = @(Get-ChildItem -File -LiteralPath $Directory)
if (Compare-Object $expected $files.Name -CaseSensitive) {
    throw 'A saída contém itens ausentes ou externos à matriz de widgets sintéticos.'
}
foreach ($file in $files) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'A captura deve ser um arquivo local gerado pelo teste.'
    }
    $stream = $file.OpenRead()
    try {
        $header = [byte[]]::new(24)
        $stream.ReadExactly($header)
        if ([Convert]::ToHexString($header[0..7]) -ne '89504E470D0A1A0A' -or
            [Text.Encoding]::ASCII.GetString($header, 12, 4) -ne 'IHDR') {
            throw 'A captura deve ter formato PNG.'
        }
        $width = [BitConverter]::ToUInt32([byte[]]$header[19..16], 0)
        $height = [BitConverter]::ToUInt32([byte[]]$header[23..20], 0)
        if (!$file.Name.StartsWith("${width}x${height}-", [StringComparison]::Ordinal)) {
            throw 'Dimensões da captura divergem da resolução declarada.'
        }
    } finally {
        $stream.Dispose()
    }
}
Write-Output "$($files.Count) capturas permitidas verificadas."
