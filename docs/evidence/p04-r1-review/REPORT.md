# P04-R1 — Revisão complementar e segurança de publicação

**P04-R1 READY FOR ACCEPTANCE**

Referência revisada em `e743ded80651a0e7816edceb3323f39c25d915f7`. A candidata anterior foi `eb717ebb604c4a4b67e6ce5c0f213015ee2349e5`. [CI da P04](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911)

## Reprocessamento e integridade

Após falha ou cancelamento com origem comprovada, **Tentar converter novamente** abre uma nova tentativa mediante confirmação. O SQLite registra a proveniência e a linhagem da tentativa. O pipeline revalida mídia, tamanho, SHA-256 e identidade física, copia as faixas completas e preserva as origens. A cópia do reaproveitamento também precisa manter tamanho e SHA-256 da mídia de origem. O FFprobe lê o arquivo sob proteção de escrita e exclusão e o mesmo comprovante é exigido ao publicar.

A migração 5 é aditiva. As migrações 1 a 4 ficam preservadas. Comprovantes ausentes, parciais ou incompatíveis exigem novo planejamento. Uma publicação incerta fica bloqueada para reconciliação. [ADR 0008](../../decisions/0008-p04-r1-source-provenance.md)

A suíte Flutter confirmou reprocessamento de duas faixas com zero chamadas ao yt-dlp, tentativa auditável, descarte de downloads parciais para esse fim e recusa de origens alteradas. A migração de um banco v4 preenchido conservou tarefas, histórico, atestação, propriedade e decisão de substituição. A cobertura de cópia inclui divergência de conteúdo com mesmo tamanho, troca de identidade depois da validação, falha na criação e cancelamento durante cópia de 128 MiB.

## Interrupções e concorrência em NTFS

| Cenário | Estado verificado |
| --- | --- |
| A · Após a intenção, antes do backup | Alvo anterior e nova mídia de staging preservados. Intenção persistida. |
| B · Após backup, antes de publicar | Alvo ausente, nova mídia em staging e backup íntegro. Intenção preservada. |
| C · Após publicar, antes do commit | Nova mídia física e backup íntegros. Propriedade SQLite anterior e tentativa sem sucesso. |
| D · Após commit, antes da limpeza | Propriedade do novo arquivo, sucesso no SQLite e origem preservada no staging. |
| E/F · Ocupação concorrente e restauração bloqueada | Arquivo concorrente preservado. Backup e mídia nova disponíveis. Tentativa interrompida. |
| G · Renomear ou substituir diretórios protegidos | Mudanças recusadas no outro processo. Publicação concluída com backup íntegro. |
| H · Inserir junction no alvo durante a substituição | Junction e sua sentinela intactas. Backup e nova mídia preservados. |
| I · Alterar o alvo depois da autorização | Alteração detectada antes da intenção. Sem substituição. |
| J · Abortar a transação de confirmação | Intenção e arquivos preservados. Propriedade SQLite anterior. Reexecução bloqueada. |

Os casos A a D terminaram o proprietário com `TerminateProcess` a partir de outro processo, depois de uma barreira determinística. A suíte verificou SHA-256, propriedade, tentativa e intenção a partir de uma nova conexão. Os casos E a J exercitaram as mesmas rotinas reais de publicação e SQLite com falhas controladas. A cobertura diz respeito a encerramento de processo e concorrência em NTFS. Perda de energia e falha física do armazenamento ficam fora dos ensaios.

## MP3 autorizado

O proprietário autorizou somente o vídeo-base da P04 para a validação adicional de áudio. Em ambiente separado, o yt-dlp fez uma transferência de faixa de áudio. O FFprobe confirmou contêiner MP3, áudio de 192 kbps e capa MJPEG marcada como imagem anexada. O resultado tem 366,910 s e 8.875.964 bytes. As 50 tarefas existentes ficaram fora do teste. [Inspeção sanitizada](mp3-autorizado.json)

A primeira execução interrompida deixou somente um arquivo parcial de origem. A investigação identificou a incompatibilidade do compartilhamento de escrita dos handles de diretório com os renames. A execução final usou compartilhamento de leitura e escrita, bloqueio de exclusão, verificação de atributos por handle e rename sem sobrescrita. A origem Opus de 5.989.033 bytes e o MP3 final foram conferidos contra seus comprovantes no SQLite.

## Conversões sintéticas e regressão

Os motores locais confirmaram remux, recodificação, vídeo mudo, faixas independentes, MP3 a 320, 192, 128, 224, 144 e 8 kbps, rejeição de 225 kbps e tags Unicode com capa. O teste de interface confirmou a rejeição de 225 kbps antes de aplicar as opções. [Conversões sintéticas](conversoes-sinteticas.json)

O agente executou `flutter pub get --enforce-lockfile`, formatação e análise com código de saída 0. O Release local compilou como PE x64. Foram aprovados 102/102 testes Flutter, 1/1 verificação do ICO, 14/14 testes nativos e 9/9 verificações em processos independentes. Cada suíte conferiu quatro sentinelas e a integridade do perfil Windows original.

[Isolamento](isolamento.json) · [Confirmação do reprocessamento](reprocessamento-confirmacao.png) · [Progresso da conversão](reprocessamento-progresso.png)

## Privacidade

A exposição confirmada ocorreu no resultado de uma captura da automação no chat anterior, quando outra janela ficou sobreposta. A inspeção nesta revisão conferiu os dois commits da P04, as duas imagens versionadas e seus manifestos, seis logs locais preservados, os logs hospedados das duas execuções P04 e da candidata P04-R1 e os dois ZIPs anteriores. Os marcadores examinados não apareceram nas superfícies de texto verificadas. Os arquivos hospedados contêm apenas as entradas do pacote e o manifesto. O resultado limita-se aos canais examinados.

A automação da P04-R1 produz evidências visuais exclusivamente pelo `RepaintBoundary` do teste de integração, com caminhos e itens sintéticos. O proprietário autorizou auxílio corretivo em tarefa separada. [Resultados sanitizados da inspeção](privacidade.json) · [Política de captura](../../decisions/0008-p04-r1-source-provenance.md#interrupção-de-processo-e-evidências)

## CI e distribuição

O GitHub Actions concluiu a execução nº 16 com sucesso no commit `df718b510732c435576b90c7445e4f3b1522a4ec`. O agente baixou o ZIP de 14.358.672 bytes, conferiu seu SHA-256 `1c7fc5cf591b5d6d89f03c2fc5edb933987b51b6138c0e4fcbf5aa78c32f8ded` contra o valor publicado e verificou tamanho e hash dos 15 arquivos internos, além da arquitetura PE x64 do executável. O manifesto mantém os hashes do build local e do build hospedado em registros próprios. [GitHub Actions](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612) · [Artefato Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612/artifacts/16198560128) · [Manifesto SHA-256](SHA256.json)

## Homologação e limites

A homologação manual da P04-R1 está pendente. A publicação exige NTFS em unidade local fixa; destinos UNC ficam bloqueados. A P05 aguarda aprovação formal. [Registro de aceite](ACCEPTANCE.md)
