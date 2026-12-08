# MediaFlow — P03-R1

**P03-R1 READY FOR ACCEPTANCE**

## Referência

O `main` iniciou limpo no SHA `c1fcacd7f826ac391a0aabf196d485d5835f3a9c` e alinhado à referência remota. Entre esse SHA e `6cd6b9dbf136b99c4029ece920ad3a958a3b2b60`, a diferença é documental. O parecer recebido confirma a arquitetura e o artefato anteriores e pede ajustes antes do aceite. [CI da P03](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935)

## Revisão implementada

- O catálogo distingue contagem extraída, total conhecido e posições de playlist. As lacunas demonstráveis são exibidas sem ID nem metadados. Índices inválidos, contagens incompatíveis e casos parciais detectáveis são recusados.
- A inspeção distingue streams de mídia de capas, valida as propriedades estruturais e permite vídeos mudos quando legítimos. O resultado de validade depende também do vínculo entre histórico e arquivo.
- O histórico sem atestação tem identidade desconhecida mesmo quando a estrutura é aceitável. A migração 3 adiciona armazenamento opcional de atestações. A substituição e o reaproveitamento conservam a observação usada na confirmação. [Contrato e gates da P04](../../decisions/0006-p03-r1-artifact-integrity.md)
- Cada suíte utiliza um perfil temporário exclusivo com sentinelas. Tamanho, presença e SHA-256 dos arquivos sentinela e do perfil real são comparados antes e depois. O resultado registra indicadores sem expor caminhos do perfil ou hashes dos arquivos privados.

## FFprobe real em Windows

FFmpeg e FFprobe foram conferidos pelos hashes dos binários utilizados na P02. A inspeção executou o serviço pelo host Windows em clipes sintéticos de um segundo gerados localmente. O MP4 sem faixa de áudio passou quando mudo era permitido e foi recusado quando áudio era obrigatório. O MP4 com H.264 e AAC e o MP3 de 192 kbps passaram. Um MP4 com bytes inválidos foi recusado. Os cinco resultados corresponderam à expectativa. Nenhum conteúdo do YouTube foi usado nesta rodada.

## Regressão local

| Verificação | Resultado |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS. O pin 3.0.8 de `crypto` passou de transitivo a direto, com a mesma versão e o mesmo hash. |
| Formatação Dart, análise Flutter | PASS. 65 arquivos verificados e nenhuma ocorrência na análise. |
| Testes Flutter | PASS 69/69. Inclui testes de catálogo, identidade, substituição de mesmo tamanho, hard links e migração. |
| Geração e validação do ICO | PASS 1/1. Os nove recursos incorporados coincidem com o ICO aprovado. |
| Build Windows Release | PASS. Executável, host do ProcessRunner, Flutter e SQLite com cabeçalhos PE x64. |
| Integração nativa Windows | PASS 12/12 em Debug, com a regressão P01/P02-R1 e o fluxo novo da P03. |
| Isolamento | PASS nas três suítes. As quatro sentinelas e a presença, o tamanho e o SHA-256 dos arquivos observados no perfil real permaneceram iguais. [Resultados sanitizados](isolamento.json) |

O novo cenário Windows consulta uma playlist simulada, escolhe o tipo de um link misto, aplica opções globais e individuais, filtra a lista sem perder a seleção e resolve conflito de nome na prévia. Duas tarefas reaparecem na fila após recriar o aplicativo. O SQLite contém zero tentativas de execução, e o arquivo que motivou o conflito permanece igual.

A primeira execução nativa foi interrompida porque o teste aguardava o fim da animação enquanto o diálogo de prévia estava aberto. A segunda identificou que a mesma mensagem aparecia no cartão e no diálogo. A suíte final limita a espera à abertura do diálogo e verifica a mensagem dentro dele. As checagens do perfil permaneceram íntegras nessas execuções.

As imagens mostram a interface real do teste nativo com dados simulados e perfil temporário. [Escolha do link misto](link-misto.png) · [Playlist filtrada](playlist-filtrada.png) · [Opções globais](opcoes-globais.png)

A cobertura de caminhos reais inclui junctions, hard links, conflitos e reservas concorrentes em NTFS. Para UNC, foi testada a sintaxe sem conectar a uma rede. A homologação em compartilhamento real permanece pendente.

## GitHub Actions e artefato

A execução nº 12 passou no commit `f69cfdae0ad9493b2875033e1e56e8e42f3e91c9`. O log registra 12 testes nativos aprovados, a verificação de isolamento executada com código 0 e a publicação de 16 arquivos, incluindo o manifesto SHA-256 interno. [Execução nº 12](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086) · [Job Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086/job/147464557097)

| Propriedade | Valor |
|---|---|
| Artefato | [MediaFlow-Windows-x64-P03-R1](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086/artifacts/16167149654) |
| Tamanho do ZIP | 14.251.518 bytes |
| SHA-256 do ZIP informado pelo GitHub Actions | `43acfc99c8f02dedf2dbda67f91d79dc22de4c3c37041602cf8f2d57b3bb6e29` |
| Manifesto das evidências e do Release local | [SHA256.json](SHA256.json) |

A homologação manual aguarda confirmação. [Registro de aceite](ACCEPTANCE.md)
