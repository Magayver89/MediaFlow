# Backlog inicial
**P01-R1 APPROVED — READY FOR P02.** A autorização para a P02 foi recebida.

- [x] P01-T01 Criar projeto Flutter mediaflow, Windows x64, nome MediaFlow.exe; fixar SDK/dependências e CI.
  - Builds Debug e Release homologados. O workflow publicou o pacote Release com manifesto SHA-256.
- [x] P01-T02 Material 3, identidade SVG, temas, navegação pt-BR, configurações e acessibilidade.
  - Identidade aprovada e homologação manual 9/9 PASS. Os nove quadros do ícone incorporado foram conferidos no executável.

Consulte o [aceite da P01-R1](docs/evidence/p01-r1-native-validation/ACCEPTANCE.md).

- [x] P02-T01 SQLite, migrações, índices e repositórios; persistência e recuperação.
- [x] P02-T02 ProcessRunner Windows, stdout/stderr, UTF-8, timeout, cancelamento, mocks.
- [x] P02-T03 Descoberta e diagnóstico de motores, espaço e permissões.
- [x] P02-R01 Inicializar SQLite ao abrir o aplicativo e separar a recuperação da fila.
- [x] P02-R02 Verificar o encerramento da árvore de processos por timeout em execuções repetidas.

**P02-R1 APPROVED — READY FOR P03.** O proprietário confirmou 11/11 cenários manuais e autorizou a P03. [Registro do aceite](docs/evidence/p03-metadata-and-playlists/REPORT.md#aceite-da-p02-r1)

- [x] P03-T01 Validar links, consulta individual/playlist, escolha em link misto.
  - Consultar playlists grandes com leitura incremental de JSON, limites de memória e tratamento explícito de respostas incompletas ou truncadas.
  - Preservar metadados existentes quando a consulta simplificada omitir campos. Tratar vídeos indisponíveis e itens sem ID acessível.
- [x] P03-T02 Lista pesquisável, seleção, somente novos, opções globais/individuais.
- [x] P03-T03 Sanitizar títulos e caminhos, planejar pastas e tratar conflitos. A criação da pasta ocorre na execução do pipeline.
  - Identificar aliases físicos e colisões de caminhos Windows. Manter os títulos originais, sem numeração ou ID no nome dos arquivos.
- [x] P03-T04 Duplicidade por ID/perfil/destino, existência/validade, concorrência e planejamento de reaproveitamento.

- [x] P03-R01 Reconstruir lacunas demonstráveis e distinguir respostas parciais e bloqueios.
- [x] P03-R02 Validar estrutura de mídia, distinguir capa de vídeo e verificar áudio conforme a expectativa.
- [x] P03-R03 Verificar identidade de artefatos por registro e vincular autorizações às observações do arquivo.
- [x] P03-R04 Isolar as suítes Windows e comprovar o fluxo nativo de consulta e registro.

**P03-R1 APPROVED — READY FOR P04.** O proprietário aceitou 17/17 cenários manuais. [Registro do aceite](docs/evidence/p04-download-and-conversion/REPORT.md#aceite-da-p03-r1)

- [x] P04-T01 Download por perfis Original, até 1080p, até 720p e até 480p; faixa somente de áudio para MP3.
- [x] P04-T02 Conversão MP4/MP3, remux, FFprobe, publicação segura, metadados e capa.
  - Aplicar o contrato estrutural e registrar a identidade física e o SHA-256 do artefato publicado.
  - Vincular a autorização de substituição ao destino e à identidade observada. Revalidar contenção física, reservas, alvo da substituição e origem de reaproveitamento imediatamente antes da publicação. Exigir nova validação quando a observação divergir.
  - Invalidar a propriedade atual das associações incompatíveis após uma substituição autorizada e preservar o histórico de tentativas e artefatos.
  - Preparar reconciliação entre publicação física e registro SQLite, com tratamento de interrupções. [Gates de publicação](docs/decisions/0006-p03-r1-artifact-integrity.md#requisitos-da-p04)

**P04 READY FOR REVIEW.** A regressão local e o CI Windows passaram. A P05 aguarda revisão e aprovação formal da P04. [Evidências da P04](docs/evidence/p04-download-and-conversion/REPORT.md)

- [x] P04-R01 Reprocessar explicitamente origens completas e verificáveis, com nova tentativa.
- [x] P04-R02 Verificar tamanho, SHA-256 e identidade física da cópia até a publicação.
- [x] P04-R03 Exercitar encerramento abrupto e concorrência com processos Windows independentes.
- [x] P04-R04 Inspecionar o alcance das evidências anteriores e restringir capturas ao aplicativo em teste.

**P04-R1 READY FOR ACCEPTANCE.** A regressão e a conferência do ZIP publicado passaram. A P05 aguarda homologação formal. [Evidências da P04-R1](docs/evidence/p04-r1-review/REPORT.md)

- [x] P04-R2 — Diagnosticar GPUs e validar codificadores com FFmpeg e FFprobe.
- [x] P04-R2 — Seleção de encoder, perfis, configurações SQLite, progresso e fallback auditável.
- [x] P04-R2 — Medir conversões e o pipeline com mídia sintética. [Resultados](docs/evidence/p04-r2-performance/REPORT.md)
- [x] P04-R2 — Validar a candidata de desempenho no CI Windows x64 e conferir o pacote publicado. [Manifesto](docs/evidence/p04-r2-performance/SHA256.json)
- [x] P04-R2 — Reunir consultas, opções, conflitos, autorização e progresso no Início.
- [x] P04-R2 — Persistir a lista de trabalho, integrar tarefas legadas e apresentar biblioteca com integridade verificada.
- [x] P04-R2 — Validar o CI e conferir o ZIP da candidata unificada. [Manifesto](docs/evidence/p04-r2-unified-workspace/SHA256.json)
- [ ] P04-R2 — Homologar manualmente a candidata unificada com o proprietário.

A homologação da P04-R2 identificou quatro correções e ficou pendente. [Relatório da P04-R2](docs/evidence/p04-r2-unified-workspace/REPORT.md)

- [x] P04-R3-01 Seleção coletiva e individual de rascunhos e tarefas elegíveis, com contagem única.
- [x] P04-R3-02 Limpeza visual preserva arquivos, reservas e histórico. Reconsulta restaura a tarefa pendente existente.
- [x] P04-R3-03 Início direto da seleção ou de uma tarefa, com diálogo específico para conflito.
- [x] P04-R3-04 Barra responsiva alinhada e contagem no botão principal.
- [x] P04-R3 Compilar, validar e conferir o pacote do CI Windows x64. [Manifesto](docs/evidence/p04-r3-workspace-fixes/SHA256.json)
- [ ] P04-R3 Homologação manual do proprietário.

**P04-R3 READY FOR ACCEPTANCE.** A P05 aguarda homologação formal. [Evidências da P04-R3](docs/evidence/p04-r3-workspace-fixes/REPORT.md)

- [x] P04-R4-01 Implementar área de trabalho compacta e barra fixa com as ações principais.
- [x] P04-R4-02 Agrupar pelo ID persistido e aplicar preferências da playlist e seleção coletiva.
- [x] P04-R4-03 Planejar extensão, preservar bytes ou unificar por cópia de streams e registrar a publicação no SQLite.
- [x] P04-R4 Validar o CI Windows x64 e conferir o ZIP e os 15 arquivos do pacote publicado.
- [x] P04-R4 Conferir o protótipo HTML interativo no navegador local. O proprietário confirmou os cenários.
- [x] P04-R4 Corrigir o espaçamento e a flexão dos contadores, executar a regressão e conferir o pacote atualizado.
- [ ] P04-R4 Homologação formal pelo proprietário.

**P04-R4 READY FOR ACCEPTANCE.** A P05 aguarda homologação formal. [Evidências da P04-R4](docs/evidence/p04-r4-modern-workspace-native-download/REPORT.md)

- [x] Consolidação P04-R4-C01. Persistir autorizações, validar lotes de 50 e avançar após HTTP 429 individual.
- [x] Consolidação P04-R4-C02. Remover staging vazio com identidade comprovada.
- [x] Consolidação P04-R4-C03. Sincronizar a biblioteca e liberar novas reservas após ausência confirmada.
- [x] Validar o pacote integrado MediaFlow-Windows-x64-P04-R4-Final. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127) · [Artefato](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784)
- [x] Homologação manual da candidata consolidada. [Roteiro](docs/evidence/p04-r4-final-corrections/ACCEPTANCE.md)

**P04-R4 APPROVED. P05 AUTHORIZED (11/12/2026).**

- [x] P05-T00 Conferir `main` após fetch manual e validar a referência [P05](docs/design/p05/README.md) no navegador local.
- [x] P05-T01 Implementar legendas opcionais com identidade própria, idiomas, SRT/VTT e faixa selecionável MP4.
- [x] P05-T02 Implementar autorização durável e despacho com 1 a 5 vagas de transferência.
- [x] P05-T03 Implementar limite independente de processamento e controle de staging.
- [x] P05-T04 Implementar Iniciar, Pausar, Pausando e Continuar fila.
- [x] P05-T05 Implementar Parar e aguardar etapas críticas.
- [x] P05-T06 Implementar controles individuais e reprocessamento por origem verificada.
- [x] P05-T07 Exibir sucessos sobre o total congelado da playlist e manter o progresso de cada ID.
- [x] P05-T08 Recuperar sob exclusividade e acrescentar migrações 10–12.
- [x] P05-T09 Exibir eventos da fila e estados de legendas na biblioteca.
- [x] P05 Executar a regressão Windows e conferir o artefato do GitHub Actions, o manifesto interno e o commit compilado. [Relatório](docs/evidence/p05-subtitles-queue-recovery/REPORT.md)
- [x] P05 Homologação formal concluída na P05-R1. [Aceite](docs/evidence/p05-r1-review/OWNER-ACCEPTANCE.md)
- [x] P05-R1 Reproduzir a falha entre lotes, centralizar o bloqueio sob a trava do perfil e validar tentativas sem lote.
- [x] P05-R1 Executar a regressão local isolada e o build Release x64. [Evidências](docs/evidence/p05-r1-review/REPORT.md)
- [x] P05-R1 Conferir o Release, o manifesto interno e as seis capturas publicadas pelo CI. [Manifesto](docs/evidence/p05-r1-review/SHA256.json)
- [x] P05-R1 Aceite formal do proprietário: 17 cenários em 14/12/2026. [Aceite](docs/evidence/p05-r1-review/OWNER-ACCEPTANCE.md)

**P05-R1 APPROVED. P06 AUTHORIZED.**

- [x] P06-T00 Publicar a proposta visual, sincronizar `main` no GitHub Desktop e conferir interativamente o [protótipo P06](docs/design/p06/README.md).
- [ ] P06-T01 Modos de autenticação exclusivos e teste explícito; nenhum segredo em logs/DB.
- [ ] P06-T02 Ampliar o diagnóstico de acesso e fornecer logs exportáveis. A classificação operacional, as pausas globais e as tentativas transitórias da fila constam na P05.
- [ ] P06-T03 Atualizador de motores e app com integridade, teste e rollback.

**P06 BLOCKED.** Implementação local e gates discriminados no [relatório P06](docs/evidence/p06-auth-diagnostics-updates/REPORT.md). A P07 aguarda o aceite formal.
- [ ] P07-T01 Clipboard opt-in e múltiplos links; bandeja, notificações.
- [ ] P07-T02 Polimento visual, teclado, contraste e resolução de telas.
  - Avaliar controles fixos durante a rolagem, qualidade por cartão, duração acumulada da seleção e aproveitamento da largura disponível.
- [ ] P08-T01 Testes determinísticos e Windows real conforme TESTS.md.
- [ ] P08-T02 Instalador/portátil, ícone ICO gerado do SVG, licenças e revisão de marca.
- [ ] P08-T03 Aceite, changelog e release 1.0.0.

## P06-R1

- [x] Sincronizar a base publicada e conferir os artefatos históricos da P06.
- [x] Exportar o diagnóstico sanitizado e registrar eventos duráveis da fila nos logs técnicos.
- [x] Exercitar a atualização e o rollback de pacote completo, a restauração manual dos motores e a limpeza de staging após interrupção real em laboratório Windows isolado.
- [ ] Encerrar os gates do atualizador, saúde, restauração e recuperação integrada.
- [ ] Fechar a matriz visual e verificar os artefatos da revisão.
- [ ] Registrar aceite formal antes da P07.

**P06-R1 BLOCKED.** [Evidências da P06-R1](docs/evidence/p06-r1-completion/REPORT.md)

## P06-R2

- [x] Sincronizar a base `51a39de` pelo GitHub Desktop e verificar os artefatos da R1.
- [x] Vincular Firefox à identidade física e uniformizar a política de miniaturas no catálogo, SQLite e cliente HTTP.
- [x] Separar saúde preliminar de abertura operacional no diário de atualização.
- [x] Executar os pontos de interrupção do atualizador Windows, incluindo G em migração sintética com rollback transacional.
- [x] Validar a evolução SQLite pelo atualizador real com candidata sintética v15, falha, interrupção e bloqueio do rollback incompatível após gravações.
- [x] Instalar isoladamente yt-dlp, Deno e FFmpeg/FFprobe de fontes oficiais e validar suas sondagens funcionais.
- [ ] Completar os ensaios negativos por grupo de motores em condições de interrupção, dependência alterada e bloqueios concorrentes.
- [ ] Concluir a matriz de homologação visual nos estados pendentes.
- [x] Registrar o parecer de entrega com regressão, CI e artefatos conferidos.

[Evidências da P06-R2](docs/evidence/p06-r2-final-gates/REPORT.md)

## P06-R3

- [x] Sincronizar `main` pelo GitHub Desktop e conferir o manifesto da R2.
- [x] Registrar a restrição permanente de captura e auditar os ZIPs da R2.
- [x] Validar a matriz de interrupções, bloqueios e restauração dos três grupos.
- [x] Validar os estados visuais da candidata nas três resoluções e temas.
- [x] Reexecutar a regressão, publicar pelo CI e conferir os dois ZIPs.
- [x] Registrar a homologação formal do proprietário (16 cenários, 15/12/2026). [Aceite](docs/evidence/p06-r3-acceptance/OWNER-ACCEPTANCE.md)

**P06-R3 APPROVED. P07 AUTHORIZED.** [Evidências da P06-R3](docs/evidence/p06-r3-acceptance/REPORT.md)

## P07 — execução autorizada

- [x] P07-T00 Sincronizar `0fe2ac0` pelo GitHub Desktop e conferir o [protótipo P07](docs/design/p07/README.md) no Edge isolado.
- [x] P07-T01A Implementar revisão de links e sugestões opt-in do clipboard.
- [x] P07-T01B Implementar bandeja, ciclo de vida e notificações opcionais com as travas da P06.
- [x] P07-T02A Implementar duração conhecida, atalhos locais, acessibilidade e acabamento restrito ao contrato visual.
- [x] P07-T03 Executar a regressão e conferir o CI, o pacote Windows e as capturas publicados.
- [x] Registrar a homologação formal da P07 pelo proprietário (12 cenários, 15/12/2026). [Aceite](docs/evidence/p07-usability-tray-notifications/OWNER-ACCEPTANCE.md)

**P07 APPROVED. P08 AUTHORIZED.** [Evidências P07](docs/evidence/p07-usability-tray-notifications/REPORT.md) · [Roteiro](docs/evidence/p07-usability-tray-notifications/ACCEPTANCE.md)

## P08 — execução autorizada

- [x] P08-T00 Publicar e conferir o [protótipo interativo](docs/design/p08/README.md) em perfil de navegador isolado.
- [x] P08-D01 Registrar GitHub Releases em `Magayver89/MediaFlow` como canal oficial e preservar a origem do atualizador.
- [x] P08-D01 Consolidar a [auditoria](docs/evidence/p08-distribution-release/AUDIT.md) do histórico, logs, artefatos, capturas e dependências. Registrar limites e o achado de metadados pessoais. Visibilidade sob controle do proprietário. Licença do código-fonte pendente.
- [ ] P08-T01 Regressão e validação Windows em máquina limpa, instalação, primeira abertura, atualização e desinstalação.
- [ ] P08-T02 Preparar instalador e ZIP, manifestos, dependências, licenças e revisão de marca; documentar canal de distribuição e assinatura, sujeitos à decisão do proprietário.
- [ ] P08-T03 Preparar candidata 1.0.0, homologação e publicação oficial somente após autorização.
- [x] Conferir a compilação candidata Windows x64 e os quatro artefatos do CI, incluindo SHA-256, manifestos e capturas sintéticas. [Distribuição](docs/evidence/p08-distribution-release/DISTRIBUTION.md)

**P08 BLOCKED** — instalador inicial de laboratório e ZIP candidato preparados. Reinstalação e desinstalação seguras, validação em Windows 10 e 11 limpos e homologação continuam pendentes. [Relatório](docs/evidence/p08-distribution-release/REPORT.md)
