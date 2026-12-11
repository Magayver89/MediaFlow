# P04-R4 — Consolidação de fila, limpeza e biblioteca

**P04-R4 READY FOR ACCEPTANCE**

Validação local e CI Windows concluídos. O GitHub Actions compilou o commit `7033ee842863c5ca933eafac9bfcdc9fe29985a6`. A homologação manual da candidata atual permanece pendente. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127) · [Pacote MediaFlow-Windows-x64-P04-R4-Final](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784)

O proprietário relatou a interrupção aparente após cinco vídeos, diretórios de staging vazios e arquivos excluídos ainda presentes na biblioteca. A investigação usou a base `45258d4a311f827ac5a471c633eb745f745330ad`, bancos isolados e transferências simuladas. A revisão do banco real depende de autorização específica. As contagens e o motivo da interrupção da playlist do proprietário permanecem sem comprovação direta.

## Diagnóstico da fila

O laço de execução percorria o conjunto autorizado sem um limite de cinco. Um bloqueio global encerrava o laço e o controlador descartava os IDs autorizados ao terminar. A classificação anterior também tratava mensagens genéricas como `unable to download` e qualquer HTTP 4xx como falha global. A consulta de formatos de Original abortava o planejamento inteiro quando uma consulta individual falhava.

A consolidação persiste a ordem, as opções e os resultados do lote sob o bloqueio exclusivo do executor. **Continuar fila** retoma os pendentes elegíveis por ação explícita. Pela orientação final do proprietário, HTTP 429 termina a tentativa do vídeo e a fila segue, sem repetir esse vídeo. A autenticação e a verificação humana pausam o lote. O cenário do modo Original mantém os formatos válidos já consultados, registra os erros por item e segue consultando os demais.

Os ensaios sintéticos cobriram a seleção de 50 e 63 itens com playlists recolhidas. O lote sequencial com 50 autorizados concluiu todos na ordem, excluindo o item desmarcado. Com HTTP 429 no quinto, os outros 49 concluíram e o quinto teve uma tentativa registrada. Um caso de HTTP 429 durante transferência conservou o parcial e avançou. Com autenticação no quinto, o SQLite preservou os 45 seguintes e **Limpar lista** preservou suas autorizações. A continuação explícita processou os pendentes e avançou após duas falhas individuais de teste. O cancelamento antes da primeira tentativa preservou os IDs.

## Staging e biblioteca

Ao confirmar a publicação, o executor remove arquivos temporários que ainda correspondem aos comprovantes. Em seguida, mantém os ancestrais protegidos, reabre o staging sem seguir redirecionamentos e solicita ao Windows a exclusão pelo handle cuja identidade acabou de conferir. Origem mantida, arquivo desconhecido, backup e publicação incerta preservam o staging. A ação de manutenção usa o bloqueio da execução. Pastas antigas sem identidade persistida permanecem no destino.

Para arquivos publicados, a sincronização confronta o volume e a identidade do registro. Se a ausência for confirmada novamente sob exclusividade, a transação inativa o artefato, solta a associação do caminho e torna a ocorrência novamente elegível. A biblioteca ativa e o filtro de histórico separam esses registros. Os ensaios com MP4, MP3, WebM e MKV verificaram a preservação de arquivo movido, a diferença entre alteração e substituição e a reabertura da seleção após a ausência. Um ensaio MP4 publicou novamente com o mesmo nome e preservou a tentativa anterior. Nenhum arquivo físico é excluído pelo sincronizador.

As verificações locais de staging passaram com recodificação MP4, remux, MP3, Original único, Original com faixas separadas, reaproveitamento e reprocessamento. A manutenção removeu uma pasta vazia com prova registrada e preservou a equivalente sem prova. Em uma biblioteca sintética de 500 entradas, a sincronização inativou 249 ausências no volume atestado e preservou 250 registros cujo volume divergia e um arquivo presente. Uma regra de leitura negada foi aplicada a um arquivo sintético e revertida após confirmar a preservação do registro.

## Migração e isolamento

As migrações 1 a 8 foram mantidas. O ensaio de migração 9 sobre banco v8 reproduziu falha de SQL, conferiu rollback, reaplicou a migração e verificou `integrity_check` e `foreign_key_check`. Os testes usam perfil temporário e quatro sentinelas. [Decisão técnica](../../decisions/0012-p04-r4-queue-and-media-maintenance.md)

## Regressão local e capturas

| Verificação executada | Resultado |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter Unit isolada | 160/160 |
| ICO isolado | 1/1 |
| Interrupções de publicação NTFS | 9/9 |
| Integração nativa Windows | 15/15 |
| Conversões sintéticas com FFmpeg e FFprobe | 10/10 |
| Matriz Original | Quatro unificações por cópia de streams, dois arquivos com SHA-256 preservado e fonte muda validada |
| Build local Windows Release | PE x64, 15 arquivos conferidos |
| Isolamento | Quatro sentinelas conferidas em cada suíte. Perfil original sem alterações. |

Foram geradas 40 capturas de widgets com dados sintéticos. As três resoluções conferidas foram 1024 × 768, 1280 × 720 e 1920 × 1080. A integração verifica a fila pausada, o motivo, a retomada explícita e a fila ativa. Com o primeiro vídeo em 50%, a barra da playlist e a barra geral mostram 1% do lote de 50. Os arquivos de captura ficam no diretório local `build/` e têm seus hashes no manifesto. [Resultados estruturados](resultados.json) · [Manifesto](SHA256.json)

## Limitações e homologação

- A confirmação anterior do proprietário diz respeito à interação com o protótipo. Os testes desta consolidação usam dados sintéticos, SQLite e NTFS locais. As transferências de fila foram simuladas. Os testes separados de conversão e Original usaram FFmpeg e FFprobe com fontes sintéticas.
- O cenário de unidade desconectada foi exercitado por divergência da atestação do volume em Windows. A remoção física de um dispositivo USB ficou para a homologação.
- A rotina preserva staging anterior à migração 9 quando a tentativa carece de prova de identidade física. A homologação manual da candidata integrada permanece pendente. [Roteiro](ACCEPTANCE.md)

## Preparação do CI Windows

As duas tentativas da primeira execução falharam na instalação do Flutter porque o runner não encontrou `unzip`. O commit seguinte acrescentou um extrator compatível que usa o `tar.exe` nativo do Windows quando `unzip` está ausente. A versão do Flutter e a referência fixada da Action foram mantidas. O teste local extraiu um ZIP sintético com espaços no caminho e verificou a rejeição de argumentos fora do contrato. [Execução inicial](https://github.com/Magayver89/MediaFlow/actions/runs/48826636762)

Com o Flutter instalado, cinco testes de renomeação e publicação retornaram falhas no runner Windows Server 2022 associadas a compartilhamento de handles. A correção restabelece o handle de publicação anterior e solicita acesso de exclusão somente depois dela. A limpeza reconfirma a identidade no novo handle, sob proteção dos diretórios ancestrais. [Execução de diagnóstico](https://github.com/Magayver89/MediaFlow/actions/runs/48827655356)

## Pacote hospedado

O CI Windows passou nas suítes obrigatórias e publicou um único artefato desta consolidação. Baixei o ZIP e confirmei seu SHA-256 contra o digest do GitHub. O manifesto interno identifica o commit compilado e corresponde aos 15 arquivos. O executável, o host de processos, o SQLite e a DLL do Flutter foram verificados como PE x64. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127) · [Artefato](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784)

- SHA-256 do ZIP hospedado `34e4c271bddade93765ca551b462c603e817bd72d237b72ac95367dbe5762a84`.
- SHA-256 de `MediaFlow.exe` hospedado `0EE437A9E98A20F90B419E9D9CA8CEF4D8285428B0E323E4AF75A9B66C561DB7`.
- O [manifesto SHA-256](SHA256.json) inclui os hashes do build local, do build hospedado, dos arquivos de evidência e das capturas locais.
