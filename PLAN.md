# Plano de implementação — MediaFlow

## Arquitetura
Flutter Material 3; Riverpod para estado (decisão técnica inicial); domínio puro Dart; SQLite local com migrações e transações; adapters para yt-dlp, FFmpeg/FFprobe e Deno. Inno Setup proposto para Windows. Bibliotecas e versões deverão ser confirmadas antes de fixar dependências; não usar versões inventadas.

Estrutura planejada: lib/core, lib/domain, lib/data, lib/services, lib/features/{home,catalog,downloads,settings}, lib/widgets; test, integration_test, assets, docs, scripts, windows. Separar interface de subprocessos e filesystem. Usar diretórios de dados por usuário e opção portátil explícita; staging no volume de destino quando necessário para publicação atômica.

## Persistência
Entidades: videos (youtube_id), playlists (playlist_id), playlist_items (playlist, posição, vídeo), jobs, artifacts, subtitles, settings, schema_migrations. Permitir repetição de um vídeo em posições diferentes. Índice de job ativo por identidade/perfil/destino; histórico de tentativas separado. Caminhos Windows normalizados sem perder caminho de exibição; detectar colisões inclusive case-insensitive. Transação para estado e artefato final, reconciliação no reinício para falhas entre filesystem e SQLite. Guardar apenas referência/configuração de autenticação, nunca conteúdo de cookies.

## Pipeline
1. Validar link/destino, consultar metadados JSON sem baixar mídia, apresentar seleção.
2. Congelar seleção e perfil de saída, resolver pasta, verificar histórico e conflitos.
3. Registrar tarefas; agendar limites separados de download/conversão.
4. Baixar em staging usando subprocesso sem shell; capturar progresso estruturado quando suportado; saída UTF-8; tratar streams e cancelamento de árvore no Windows.
5. Unificar/remux/recodificar com FFmpeg; processar metadados e legendas opcionais; FFprobe valida contêiner, streams e propriedades.
6. Publicar destino sem substituir não autorizado; concluir registro; limpar temporários só após validação. Em falha manter origem recuperável.
7. Reconciliar tarefas interrompidas; não repetir automaticamente falha de autenticação ou bloqueio de acesso.

### Desempenho na P04-R2

Descobrir adaptadores no Windows e listar encoders do FFmpeg. Exigir codificação sintética e inspeção FFprobe antes de selecionar aceleração. Escolher pelo perfil, dimensão e tempo da sonda. Preservar o remux de streams compatíveis conforme preferência e manter conversão sequencial. Registrar a configuração congelada e as tentativas de encoder no SQLite. Reaplicar verificações de integridade e publicação segura em cada resultado candidato. [ADR 0009](docs/decisions/0009-p04-r2-encoder-selection.md)

### Interface unificada na P04-R2

A migração 7 separa a lista de trabalho, suas preferências e as tarefas. O planejamento usa chaves de itens de trabalho e valida o conjunto inteiro antes de registrar os itens autorizados. A ligação entre linha de trabalho e tarefa é criada na mesma transação SQLite. O controlador de execução é mantido durante a navegação. A biblioteca local verifica o artefato quando seu cartão entra na área de exibição e novamente antes de abrir o caminho. [ADR 0010](docs/decisions/0010-p04-r2-unified-workspace.md)

### Correções da área de trabalho na P04-R3

A seleção e o envio dos IDs passam pela mesma regra de elegibilidade. O clique inicia a validação, o registro e a execução das tarefas elegíveis. A revalidação do plano e a proteção de publicação continuam obrigatórias. O diálogo de conflito vincula a substituição ao caminho, à identidade física e ao SHA-256 do arquivo observado.

A limpeza usa a tabela de visibilidade da migração 7. O controlador protege os IDs que já foram autorizados na sessão. A limpeza também protege tentativas ativas e publicações incertas registradas. Quando outra instância detém a execução, a limpeza conserva os pendentes cujos IDs de autorização não estão disponíveis. A reconsulta torna tarefas pendentes correspondentes visíveis.

## Fases
- P00: documentação/identidade, baseline Git.
- P01: bootstrap Flutter Windows, tema, navegação, configuração, CI.
- P02: SQLite, migrações, processos, diagnóstico e simuladores.
- P03: consulta de vídeo e playlist, seleção, nomes, duplicidade e conflitos.
- P04: download e conversão MP4/MP3, validação, metadados.
- P05: legendas, fila persistente, cancelamento, histórico e reutilização.
- P06: autenticação opcional, classificação de erros, logs, atualizações verificadas.
- P07: clipboard opt-in, bandeja/notificação, acessibilidade e acabamento.
- P08: testes integrados Windows, instalador/portátil, licenças e homologação.

### Área de trabalho agrupada e formato Original na P04-R4

A migração 8 amplia o modo de saída de `jobs` e registra preferências da playlist. O planejador consulta detalhes somente quando uma seleção Original precisa completar a descrição da origem. O executor contrasta o plano congelado com os formatos atuais antes de baixar para staging. O caminho é reservado com a extensão efetiva e a publicação reutiliza as proteções NTFS e a confirmação SQLite existentes. [ADR 0011](docs/decisions/0011-p04-r4-native-output-and-grouped-workspace.md)

## Gates
Cada fase exige testes relevantes, documentação e evidência. CI com format/analyze/test e build Windows quando runner disponível. Testes externos separados dos determinísticos; usar mídia própria ou autorizada. P08 exige execução em Windows real e nenhum problema crítico aberto. Escopo funcional não muda sem aprovação.
## Consolidação P04-R4 e escalonamento futuro

A migração 9 acrescenta lotes autorizados ordenados, atestações de staging e inativação de artefatos comprovadamente ausentes. A P04 usa o bloqueio exclusivo do executor para retomar lotes, limpar staging comprovado ou sincronizar associações. [ADR 0012](docs/decisions/0012-p04-r4-queue-and-media-maintenance.md)

O executor consome a tentativa de um vídeo com HTTP 429 e segue para o próximo ID do lote. Autenticação, verificação humana e os demais bloqueios globais preservam os IDs pendentes para retomada explícita.

Na P05, prever de 1 a 5 vagas para downloads, com padrão de 1, e um controle independente de conversões, inicialmente uma. A capacidade limita a execução simultânea, e todos os itens elegíveis autorizados permanecem na fila. Com 50 itens e cinco vagas, cinco baixam e 45 aguardam. Cada conclusão libera uma vaga para o próximo, sem esperar o grupo inteiro.

## P05 — Transição autorizada

P04-R4 aprovada formalmente em 11/12/2026. P05 autorizada. Antes de implementar, abrir e comparar [referências visuais P05](docs/design/p05/README.md) com a candidata homologada. Preservar migrações 1–9; introduzir mudanças versionadas, recuperação sob exclusividade, limites independentes, máquina de estados durável e legendas opcionais. P06 permanece bloqueada até aceite formal da P05.

### Execução da P05

1. Registrar a autorização com as tarefas na mesma transação e congelar os limites, o plano e a ocorrência. Aplicar concorrência de transferência e processamento sob um coordenador por perfil.
2. Ligar os controles e indicadores ao lote persistido. Preservar os controles homologados e usar as referências clara e escura para comparar os estados da fila.
3. Registrar o estado de legendas e suas intenções independentemente da mídia. Reconciliar a publicação com prova física e preservar origens verificadas para reprocessamento e retomada.
4. Reexecutar as suítes com perfis isolados, comparar capturas de widgets, medir a fila controlada e conferir o artefato Windows x64 publicado no CI. [ADR 0013](docs/decisions/0013-p05-queue-subtitles-recovery.md) · [Critérios do proprietário](docs/evidence/p05-subtitles-queue-recovery/ACCEPTANCE.md)

### Revisão P05-R1

Reproduzir o bloqueio entre lotes em banco e destino isolados. Aplicar a verificação a todas as rotas de despacho e legendas sob a trava do perfil. Verificar registros pré-P05, reconciliação comprovada e arquivos de identidade desconhecida. Publicar a candidata Windows e as capturas de widgets em artefatos distintos do CI. [Relatório](docs/evidence/p05-r1-review/REPORT.md)

## P06 — Transição autorizada

P05-R1 APPROVED (17 cenários em 14/12/2026). P06 AUTHORIZED. Sincronizar com GitHub Desktop, ler [referência visual P06](docs/design/p06/README.md) e preservar a coluna e cartões de Configurações. Implementar autenticação mutuamente exclusiva com consentimento e testes explícitos; logs sanitizados; atualização de motores e app com verificação, exclusividade, saúde e rollback. Preservar migrações 1–12 e autorizações antigas. Não iniciar P07.

O bootstrap local da P06 usa a migração 13, a autorização por revisão e o armazenamento dos motores em diretórios separados sob a mesma trava do perfil. A integração de ativação e rollback do aplicativo completo permanece um gate próprio. [ADR 0014](docs/decisions/0014-p06-access-logging-managed-updates.md).

## P06-R1 — Conclusão dos gates da P06

Usar o SHA publicado como base do trabalho. Verificar o protocolo de atualização lado a lado, a restauração dos motores, a exportação consolidada e a recuperação de staging em perfis isolados. Manter as evidências iniciais da P06 e registrar a revisão em diretório próprio. [Decisão](docs/decisions/0015-p06-r1-application-activation.md)

## P06-R2 — Segurança e aceitação

Partir da R1 publicada, atestar a pasta Firefox, centralizar miniaturas, confirmar a abertura operacional antes da seleção definitiva e validar interrupções em laboratório Windows. Avaliar evolução de esquema com um banco sintético e rollback seguro diante de novas gravações. Consolidar a regressão, as revisões técnicas e os artefatos da R2. [Evidências](docs/evidence/p06-r2-final-gates/REPORT.md)

## P06-R3 — Validação final

Partir da candidata R2 e reproduzir falhas dos motores com processos Windows, NTFS e SQLite isolados. Exercitar a matriz visual nas três resoluções e temas usando widgets de produção e fixtures. Reexecutar A–J e a evolução de esquema com v15 restrita ao laboratório. Verificar os artefatos Windows e de capturas antes de encaminhar a homologação. [Evidências](docs/evidence/p06-r3-acceptance/REPORT.md)

## P07 — Transição autorizada

P06-R3 APPROVED (16 cenários, 15/12/2026). P07 AUTHORIZED. Sincronizar pelo GitHub Desktop sem capturas externas; conferir [referência P07](docs/design/p07/README.md). Evoluir entrada de múltiplos links e clipboard opcional, ciclo de vida da janela/tray, notificações e acabamento. Validar integração Windows em perfis isolados e a regressão P06-R3, com atenção à abertura provisória e migração, mantendo o esquema de produção 14 e migrações anteriores. Se necessária nova migração, versioná-la; a v15 sintética do laboratório não é migração de produção. P08 bloqueada.

A implementação usa uma migração aditiva para as preferências, pois `settings` é restrita aos caminhos aprovados. Os ensaios do atualizador percorrem a v15 de produção e a v16 sintética, preservando as fronteiras da P06. A validação visual cobre três resoluções e três temas e publica as capturas em artefato separado. [ADR 0017](docs/decisions/0017-p07-desktop-integration.md)

## P08 — Transição autorizada

P07 APPROVED (12 cenários em 15/12/2026). P08 AUTHORIZED. Sincronizar via GitHub Desktop sem capturas externas. Conferir [referência visual](docs/design/p08/README.md), preparar instalador e ZIP verificáveis, configuração inicial e laboratório Windows limpo. Esquema produção 15, fixture v16. Registrar dependências e licenças, canal de distribuição, marca, assinatura e compatibilidade com P06. Preparar 1.0.0 para aceite; publicação oficial somente após decisão explícita do proprietário.

### P08-D01 — Canal oficial

Usar GitHub Releases em `Magayver89/MediaFlow` e preservar a origem do atualizador. Auditar refs e histórico Git, logs e artefatos do Actions, capturas, dados privados e licenças. Registrar achados de forma sanitizada. A visibilidade e a licença do código-fonte ficam sob decisão do proprietário. Gerar os pacotes e manifestos como candidatos até a homologação e a autorização de publicação.
