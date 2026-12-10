# P04-R2 — Desempenho e aceleração de vídeo

Implementação de desempenho `d5c14a9b45b9305d7c2f810910984111ff66a3bc`, a partir da P04-R1 `d0d72e36c39e4d88034fa04d4284c2d81496e42b`. Medições locais de 09/12/2026.

## Hardware e capacidade verificada

Intel Core i7-1065G7 com 4 núcleos e 8 threads, Intel Iris Plus Graphics com driver 26.20.100.7926 e NVIDIA GeForce MX250 com driver 32.0.15.8183. FFmpeg e FFprobe 9.1 Essentials.

| Encoder | Teste local |
| --- | --- |
| Intel Quick Sync | MP4 H.264 4:2:0 gerado, inspecionado, decodificado e reproduzido. O log do FFmpeg identificou o adaptador Intel e uma sessão oneVPL configurada para hardware por D3D11. |
| NVIDIA NVENC | Encoder listado. O FFmpeg não carregou `nvEncodeAPI64.dll` e declarou requisito mínimo de driver NVIDIA 610.00 para esta distribuição. A GeForce MX250 ficou indisponível para a configuração testada. |
| AMD AMF | Encoder listado. O inventário do Windows não identificou GPU AMD neste ambiente. |
| libx264 | MP4 aprovado na inspeção com os três perfis de software. |

O contador Windows filtrado pelo PID de uma codificação QSV de 12 segundos não devolveu amostras VideoEncode. Uma segunda coleta via PDH com a fonte de 120 s registrou atividade em 3D e VideoDecode para o PID do FFmpeg, sem expor um contador VideoEncode para esse processo. A sessão oneVPL e o arquivo gerado confirmam o funcionamento do encoder QSV em hardware. A porcentagem de uso do bloco de codificação e a temperatura ficaram sem medição. [Medições estruturadas](medicoes.json)

## Medição fornecida pelo proprietário

Fonte `testsrc2` de 1920 × 1080, 30 FPS, 10 s, 300 quadros sem áudio e saída descartada. Esses números medem a configuração do proprietário, com parâmetros e destino distintos dos ensaios em arquivo.

| Encoder | Tempo real | FPS | Velocidade | CPU usuário + sistema | MaxRSS | Dados codificados |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Quick Sync fast, ICQ 23 | 2,887 s | 104 | 3,44× | 2,969 s | 194.480 KiB | 9.122 KiB |
| libx264 medium, CRF 18 | 7,516 s | 40 | 1,32× | 41,187 s | 787.244 KiB | 11.793 KiB |
| libx264 veryfast, CRF 21 | 2,923 s | 103 | 3,40× | 14,281 s | 529.120 KiB | 8.035 KiB |

O Quick Sync concluiu em 38,4% do tempo do libx264 Medium e reduziu em 92,8% o tempo acumulado de CPU. O proprietário não avaliou equivalência visual nesse ensaio.

## Medições executadas pelo agente

Cada codificação usou o mesmo arquivo FFV1 sem perdas, derivado de `testsrc2` de 1920 × 1080, 30 FPS e 10 s. O remux usou como entrada o H.264 gerado pelo libx264 Medium, com cópia de stream. Tempos de parede incluem a abertura do processo, leitura da fonte, gravação do MP4 e faststart. SSIM e PSNR comparam o vídeo gerado com a fonte FFV1.

| Encoder ou operação | Tempo | FPS | Velocidade FFmpeg | CPU usuário + sistema | MP4 | SSIM | PSNR |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| libx264 medium / CRF 18 | 12,02 s | 25,92 | 0,858× | 47,80 s | 12.079.897 B | 0,981494 | 28,693 dB |
| libx264 fast / CRF 20 | 8,60 s | 36,11 | 1,20× | 40,20 s | 10.118.777 B | 0,980979 | 28,684 dB |
| libx264 veryfast / CRF 21 | 5,28 s | 60,78 | 2,01× | 22,00 s | 8.231.622 B | 0,980324 | 28,697 dB |
| Quick Sync medium / ICQ 23 | 3,21 s | 155,40 | 5,15× | 8,11 s | 9.345.410 B | 0,980662 | 28,707 dB |
| Remux | 0,42 s | — | 184× | 0,09 s | 12.079.897 B | — | — |

A comparação visual de um quadro sintético em 2 s mostrou composição e cores preservadas, com diferenças pontuais de textura e borda. Os índices e a inspeção pontual descrevem este padrão sintético.

Quick Sync processou também 120 s de fonte H.264 repetida em 24,67 s (4,99× na saída do FFmpeg). A medição sustentada vale para essa amostra. A consulta de temperatura ACPI ficou indisponível no ambiente. Os testes com VP9 + AAC e AV1 + Opus geraram MP4 com H.264 e AAC, preservaram 854 × 480 e passaram na decodificação integral. O Windows MediaPlayer avançou a reprodução em todos os três arquivos QSV ensaiados. A decodificação D3D11VA explícita passou para VP9 e falhou para AV1 na Iris Plus. A recodificação continua com decodificação em CPU para manter a compatibilidade com ambas as fontes.

## Pipeline completo

O comando `scripts/benchmark_pipeline_p04r2.dart` usa a mesma fonte FFV1 local. O adaptador de teste mede gravação da origem em substituição ao download. O resto usa os motores, staging, metadados, FFprobe, SHA-256, SQLite e publicação reais. A etapa de conversão inclui sondas quando necessárias. A coluna FFprobe também cobre a inspeção inicial da origem. A leitura SHA-256 independente ilustra o custo de uma passagem adicional, afetado pelo cache de disco.

| Medida | libx264 Medium | Automático Equilibrado |
| --- | ---: | ---: |
| Total até commit e publicação | 14.820 ms | 12.471 ms |
| Cópia da origem | 18 ms | 372 ms |
| Diagnóstico | — | 5.514 ms |
| Decodificação + codificação | 10.208 ms | 2.510 ms |
| Remux para metadados | 419 ms | 223 ms |
| Inspeções FFprobe | 778 ms | 712 ms |
| Hash isolado de uma leitura | 459 ms | 154 ms |
| Da intenção de publicação ao sucesso | 211 ms | 110 ms |

O ganho medido depende de quanto tempo a tarefa passa codificando. Rede e capa remota ficaram fora da amostra, e o tempo das ferramentas inclui sua inicialização. O remux foi mais rápido que recodificar um vídeo já compatível. A validação redundante do mesmo resultado foi eliminada. Permanecem a validação estrutural, o carimbo protegido da saída e a verificação de identidade e SHA-256 imediatamente antes do rename. O faststart continua na saída MP4 de mídia e na versão com metadados, para preservar a validade do resultado caso a etapa opcional falhe.

[Opções de encoder e proteção do pipeline](../../decisions/0009-p04-r2-encoder-selection.md) · [Medições estruturadas](medicoes.json)

## Escopo de aceite

Dependências fixadas, formatação, análise e build Release Windows x64 passaram. As suítes locais passaram com 110 testes Flutter, 14 testes nativos, nove ensaios de publicação em processos Windows independentes e uma validação do ICO. Todas as suítes também conferiram quatro sentinelas e o perfil real. A regressão sintética adicional verificou dez conversões ou resultados esperados. [Isolamento](isolamento.json) · [Conversões sintéticas de regressão](regressao-sintetica.json)

## GitHub Actions e pacote

O CI Windows x64 concluiu todas as etapas com sucesso. O ZIP da candidata de desempenho pesa 14.427.152 bytes. O SHA-256 informado pelo GitHub correspondeu ao arquivo baixado. Os 15 arquivos conferiram com o manifesto interno, que identifica o commit compilado. O cabeçalho do executável confirmou PE x64. O manifesto de evidências registra separadamente o build local e o pacote hospedado. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760) · [MediaFlow-Windows-x64-P04-R2](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760/artifacts/16360191736) · [Manifesto](SHA256.json)

SHA-256 do ZIP `6fd5e33e5d93559ca52b9229c2969cb68bc06a2c24f8529aab5edf7459a43159`.

**P04-R2 BLOCKED.** O complemento de desempenho está disponível para avaliação. A especificação separada para unificação da tela inicial ainda precisa ser recebida e integrada antes do aceite da P04-R2. A P05 aguarda homologação formal.
