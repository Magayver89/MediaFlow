# Plano de testes

## P06 — Acesso, diagnóstico e atualizações

- `flutter pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed` e `flutter analyze --no-pub` concluídos localmente.
- Regressão Flutter isolada com 199 testes. A cobertura P06 inclui migração v12 preenchida, rollback da migração, vínculo de revisão do lote, DPAPI, cópia privada, classificação do provedor, sanitização, catálogo, seleção transacional e ZIP.
- Matriz sintética isolada com 10 conversões e verificações de bitrate, seis cenários Original e três ensaios de legenda. Validação isolada do ICO concluída.
- 16 testes nativos Windows, 13 ensaios NTFS e Windows Release PE x64 concluídos. Quatro sentinelas preservadas em todas as suítes isoladas aprovadas. Foram geradas 11 capturas sintéticas do widget Configurações.
- Instalação e recusa por digest divergente exercitadas em perfil isolado com fixtures de Deno e FFmpeg/FFprobe. O ensaio online do yt-dlp verificou SHA-256, assinatura GPG e `--version` no perfil temporário.
- A migração 13 preservou `integrity_check` sem erros e `foreign_key_check` sem violações na fixture preenchida.
- As evidências das suítes Windows, revisão visual e gates abertos constam no [relatório P06](docs/evidence/p06-auth-diagnostics-updates/REPORT.md). A homologação manual da P06 está pendente.
A tabela define os critérios de aceite do produto. Os resultados por fase estão registrados ao final deste documento.

| ID | Cenário e resultado esperado |
|---|---|
| T01 | Link individual, playlist, misto e inválido; escolha correta, sem download prévio. |
| T02 | Playlist extensa com itens indisponíveis; seleção, filtro, inversão, somente novos e opções por item preservadas. |
| T03 | Playlist cria pasta pelo título e mídia usa título + extensão sem números/IDs; Unicode preservado. |
| T04 | Títulos reservados, caracteres inválidos, caminhos longos e traversal; saída contida no destino ou erro claro. |
| T05 | Mesmo ID/perfil/destino válido é ignorado; arquivo ausente permite nova tentativa; título alterado reconhecido. |
| T06 | Mesmo ID em MP3/MP4 ou qualidades distintas; conflito exige escolha; títulos iguais de IDs diferentes não sobrescrevem. |
| T07 | Outra playlist reutiliza arquivo compatível se autorizado; playlists homônimas não se misturam silenciosamente. |
| T08 | Duas tarefas concorrentes iguais não publicam duplicatas; crash entre arquivo e DB é reconciliado. |
| T09 | MP4 original e limites 1080/720/480; sem upscale; validar streams e resolução real; remux quando compatível. |
| T10 | MP3 320/192/128/personalizado com faixa de áudio; validar codec; metadados/capa opcionais. |
| T11 | Legendas off por padrão; oficial preferida; automática opcional; SRT/VTT, idiomas, separada/incorporada/ambas. |
| T12 | Legenda ausente/falha não impede mídia; baixar posteriormente sem baixar mídia novamente; MP3 só separada. |
| T13 | Conversão/FFprobe falha, disco cheio ou acesso negado: não concluir, não apagar origem, não publicar corrompido. |
| T14 | Fila 1–5 downloads e conversão independente; cancelar, pausar, repetir, fechar/reabrir, retomar quando possível. |
| T15 | Erro de sessão e verificação humana pausam a fila. HTTP 429 pula o vídeo afetado e segue com o próximo autorizado, sem repetir a tentativa. |
| T16 | Autenticação sem cookies por padrão; modos exclusivos; autorização explícita; dados de sessão ausentes de DB e logs. |
| T17 | Falha transitória respeita limite de tentativas; erro isolado não bloqueia outros. |
| T18 | Processo com saída UTF-8, stderr intenso, espaços, caracteres de shell e cancelamento de filhos; sem execução arbitrária. |
| T19 | Atualização oficial válida, inválida, interrompida e rollback; não atualizar durante execução. |
| T20 | Clipboard opt-in, múltiplos links, bandeja e notificação; sem exposição de dados. |
| T21 | Temas claro/escuro/sistema, navegação teclado, redimensionamento, mensagens pt-BR. |
| T22 | Instalação limpa, atualização e portátil Windows x64; dependências, ícone, desinstalação sem apagar mídia sem autorização. |

## Estratégia
Unitários com filesystem temporário, SQLite e subprocessos simulados; fixtures JSON sem dados pessoais; integração com mídia própria local e motores reais; homologação com conteúdo autorizado e ambiente Windows. Separar falhas externas do resultado de testes determinísticos. Registrar comando, versão, resultado e evidência sanitizada. Critério final: todos os testes críticos aprovados e limitações explícitas.

## Execução P01 — 07/12/2026

| Verificação | Resultado local |
|---|---|
| Resolução de dependências e lockfile | PASS |
| Formatação Dart e análise Flutter | PASS |
| `flutter test --no-pub` | PASS — 11 testes, 7 de interface e 4 do repositório de aparência |
| Geração e inspeção do ICO | PASS — 1 teste do gerador e 9 tamanhos verificados no arquivo |
| `flutter build windows --no-pub` | BLOQUEADO — toolchain Visual Studio com C++ ausente |
| `flutter test --no-pub -d windows integration_test` | BLOQUEADO — cenário nativo não iniciou |
| Workflow no GitHub Actions | NÃO EXECUTADO |

A parte automatizada de T21 cobre temas, navegação por teclado, redimensionamento, escala de texto de 200% e interface pt-BR. O aceite de T21 na janela Windows permanece pendente. Em T22, apenas o ICO isolado foi verificado. A inspeção do ícone incorporado, os cenários de distribuição e T01–T20 permanecem sem execução.

[Evidências sanitizadas e comandos](docs/evidence/p01-bootstrap/README.md).

## Execução P01-R1 — 08/12/2026

| Verificação | Resultado | Origem |
|---|---|---|
| Flutter Doctor Windows | Toolchain reconhecida no Visual Studio Community 2026 | Proprietário e agente |
| Build Release | PASS | Proprietário e GitHub Actions na execução homologada |
| Build Debug | PASS | Proprietário e agente, durante a integração nativa |
| Inicialização nativa | PASS | Proprietário |
| Identidade visual e homologação manual | APPROVED e 9/9 PASS | Proprietário |
| Formatação Dart e análise Flutter | PASS | Agente |
| Testes Flutter | 11/11 PASS | Proprietário e agente |
| Geração do ICO | 1/1 PASS | Proprietário e agente |
| Integração nativa Windows | 1/1 PASS | Proprietário e agente |
| PE x64, versão, SHA-256 e nove quadros do ícone | Verificados no Release homologado | Agente |
| GitHub Actions original | SUCCESS | GitHub Actions, conferido pelo agente |
| Workflow de publicação e upload do pacote Release | SUCCESS. 14 arquivos enviados, incluindo o manifesto do build. | GitHub Actions, conferido pelo agente |

O aceite da interface da P01 cobre o escopo de T21. Em T22, foram verificados o executável x64 e seu ícone incorporado. O instalador, a atualização e os demais cenários de distribuição estão no escopo da P08.

[Relatório P01-R1 com evidências e fontes](docs/evidence/p01-r1-native-validation/REPORT.md).

## Execução P02 — 08/12/2026

| Área | Cobertura e resultado local |
|---|---|
| SQLite | 7/7. Criação, reabertura e repetição de migração, rollback, chaves estrangeiras, playlists, concorrência, recuperação, arquivo corrompido e preferência da P01. |
| Motores e interface | 9/9. Descoberta configurada, ausência, formato de versão, executável inválido ou incompatível, timeout, erros de permissão simulados e diagnóstico sem bloqueio da interface. |
| Regressão P01 | 11/11 testes Flutter e 1/1 cenário de integração nativa. |
| Integração P02 | 8/8. Argumentos e Unicode, streams volumosos, erros de início, timeout, cancelamento concorrente, limpeza de filhos e encerramento do proprietário, armazenamento e SQLite do pacote. |
| ICO | 1/1. SHA-256 idêntico ao aprovado na P01. |
| Motores reais | 4/4 comandos de versão passaram com binários verificados por SHA-256. |
| Build Windows Release | PASS. Aplicativo, auxiliar e DLLs nativas conferidos como PE x64. |
| GitHub Actions Windows x64 | SUCCESS. Build, suíte nativa e pacote Release com 16 arquivos, incluindo o manifesto. |

A P02 cobre a infraestrutura de T08 e T18. A publicação e recuperação de mídia de T08 dependem das fases posteriores. [Relatório da P02](docs/evidence/p02-infrastructure/REPORT.md).

## Cenários para P03 e P05

| Fase | Cenário e resultado esperado |
|---|---|
| P03 | Consultar playlist grande em fluxo incremental. Respeitar o limite de memória e sinalizar resposta JSON incompleta ou truncada, sem apresentar a lista parcial como completa. |
| P03 | Reconsultar com metadados simplificados. Preservar campos antes conhecidos quando a resposta os omitir. Identificar vídeos indisponíveis e itens sem ID acessível, mantendo seus estados na lista. |
| P03 | Comparar destinos com aliases físicos, caixa e grafias equivalentes no Windows. Detectar colisões e preservar o título original no nome, sem numeração ou ID. |
| P05 | Abrir duas instâncias. Apenas a proprietária exclusiva da fila pode executar a recuperação. Simular interrupção entre publicação no disco e atualização do SQLite e reconciliar os registros com os arquivos físicos. |
| P05 | Persistir e consultar legendas sem artefato MP4 ou MP3. Aplicar as alterações de esquema por migrações versionadas sobre um banco com dados da migração inicial e confirmar a preservação dos dados. |

## Execução P02-R1 — 08/12/2026

| Verificação | Resultado |
|---|---|
| Primeira inicialização e reabertura | PASS. Migração aplicada uma vez e banco aberto com a janela inicial. Configurações, tema e tentativa ativa preservados. |
| Falha de inicialização | PASS. A interface ficou disponível com aviso. Banco corrompido preservado e abertura repetida após restabelecer o caminho. |
| Concorrência | PASS. Chamadas simultâneas na mesma instância compartilharam a abertura. Três disputas entre instâncias produziram uma migração em cada banco. |
| Timeout da árvore | PASS. Três rodadas com pai, filho e neto vivos antes de `timedOut` e handles originais sinalizados depois. |
| Regressão P01 e P02 | PASS. 33 testes Flutter, 11 testes de integração nativa e 1 teste de ICO, com formatação e análise aprovadas. |
| Compilação local | PASS. Build Windows Release e confirmação de arquitetura PE x64. |
| GitHub Actions | SUCCESS. Regressão Windows x64, build Release, 11 testes nativos e publicação de 16 arquivos, incluindo o manifesto do pacote. [Execução do workflow](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097) |

Os resultados desta seção são automatizados. Na autorização para a P03, o proprietário confirmou a homologação manual da P02-R1 com 11/11 cenários aprovados. [Relatório P02-R1](docs/evidence/p02-r1-review/REPORT.md) · [Registro do aceite](docs/evidence/p03-metadata-and-playlists/REPORT.md#aceite-da-p02-r1)

## Execução P03 — 08/12/2026

| Área | Cobertura e resultado local |
|---|---|
| Validação do link e metadados | PASS. Vídeo, playlist, misto, Shorts, Live, Music, domínios falsos, argumentos maliciosos, resposta maior que 64 KiB, UTF-8 em blocos, truncamento, limites, indisponibilidade, timeout, cancelamento e falhas globais. |
| Seleção e opções | PASS. Escolha do link misto, seleção, pesquisa, bloqueio de itens indisponíveis, qualidade, legendas e persistência das opções. |
| Arquivos e duplicidade | PASS. Unicode, nomes reservados, tamanho e contenção dos caminhos, junctions e hard links NTFS, colisões de nomes e playlists, validação de artefatos, títulos alterados e ausência de alterações em arquivos durante o planejamento. |
| SQLite | PASS. Migração aditiva da versão 1 para a 2, preservação de campos conhecidos, decisões persistidas e registro concorrente protegido. |
| Consultas autorizadas | PASS do vídeo e da playlist, executadas separadamente e restritas a metadados. |
| Regressão Flutter e ICO | 55/55 testes Flutter, 1/1 do ICO, formatação e análise aprovadas. |
| Regressão Windows x64 | 11/11 testes nativos, build Release e confirmação PE x64. |
| GitHub Actions | SUCCESS no commit `6cd6b9d`, com publicação do Release e do manifesto interno. [Execução nº 10](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935) |

[Relatório e capturas](docs/evidence/p03-metadata-and-playlists/REPORT.md)

## Cobertura complementar P03-R1

- **Playlist.** Testar entradas nulas, lacunas, total desconhecido, playlist vazia, índices repetidos ou fora do limite e respostas parciais com JSON válido. Uma falha global prevalece sobre o JSON recebido.
- **FFprobe.** Testar contêiner e marca MP4, capa, áudio obrigatório ou legitimamente ausente, codecs, altura, bitrate, duração e tamanho. Uma resposta inválida do FFprobe deve ficar com validade desconhecida. Um arquivo inválido conhecido e a ausência têm estados próprios.
- **Arquivos e histórico.** Testar IDs concorrentes para o mesmo arquivo, critérios de resolução e bitrate independentes, troca com o mesmo tamanho, origem de reaproveitamento alterada, títulos atualizados, hard links e reserva concorrente. Verificar migração aditiva de banco v2.
- **Isolamento.** Executar as três suítes com `scripts/test-isolated-windows.ps1`. Comparar presença, tamanho e SHA-256 das quatro sentinelas e dos correspondentes arquivos do perfil real antes e depois. Executar capturas a partir do teste nativo e usar dados sintéticos.
- **Fluxo Windows.** Consultar por serviço simulado, decidir o link misto, selecionar e filtrar, configurar opções globais e individuais, revisar destino e conflito, registrar no SQLite e confirmar a fila após reinstanciar o aplicativo. A tentativa de execução deve continuar ausente. Testar NTFS real e separar a verificação sintática UNC da homologação em compartilhamento real.
- **Gates da publicação P04.** Antes de escrever, conferir autorização específica, observação atual do alvo, contenção, exclusividade da reserva, origem, identidade e SHA-256. Testar interrupção entre publicação e registro. [Critérios técnicos](docs/decisions/0006-p03-r1-artifact-integrity.md#requisitos-da-p04)

| Execução local da P03-R1 | Resultado |
|---|---|
| Dependências, formatação e análise | PASS |
| Flutter unitário e widgets | 69/69 PASS |
| ICO e integração nativa | 1/1 e 12/12 PASS, com fluxo de playlist e fila da P03 |
| FFprobe real | 5/5 resultados esperados em arquivos sintéticos locais |
| Release Windows | PASS, PE x64 e 9 quadros do ícone incorporado |
| Isolamento | PASS nas três suítes, quatro sentinelas cada e comparação do perfil real antes e depois |
| UNC | Sintaxe testada. Verificação em compartilhamento real pendente. |
| GitHub Actions | SUCCESS. Regressão Windows e perfil isolado confirmados. Pacote publicado com manifesto. [Execução nº 12](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086) |

[Evidências da revisão](docs/evidence/p03-r1-review/REPORT.md)

## Execução P04 — 08/12/2026

O proprietário confirmou 17/17 cenários manuais da P03-R1. As validações a seguir foram executadas pelo agente. O aceite manual da P04 está pendente.

| Verificação local | Resultado |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter isolado | 92/92 PASS |
| ICO isolado | 1/1 PASS. Os nove quadros incorporados ao executável correspondem ao ICO gerado. |
| Build e integração nativa | Release PE x64; Debug de integração com 13/13 PASS |
| Isolamento | Quatro sentinelas e perfil original preservados nas três suítes |
| FFmpeg e FFprobe com mídias sintéticas | 10/10 verificações, incluindo remux, recodificação, sem áudio, faixas separadas, MP3, capa e Unicode |
| Publicação e persistência | NTFS real com disputa de destino, alteração da fonte, substituição com backup, supersessão, concorrência da aquisição, falhas antes e depois do rename e migração aditiva |
| Um vídeo autorizado | MP4 H.264/AAC 480p com capa, SHA-256 confirmado pelo registro SQLite e pelo arquivo |
| UNC | Execução bloqueada pela validação do destino |
| GitHub Actions | SUCCESS. Build e regressão Windows. SHA-256 do ZIP e dos 15 arquivos internos conferidos após baixar o artefato. [Execução nº 14](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911) |

[Resultados, inspeções e capturas](docs/evidence/p04-download-and-conversion/REPORT.md)

## Execução P04-R1 — 08/12/2026

| Verificação | Resultado local |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter isolado | 102/102 PASS, incluindo reprocessamento de duas faixas sem chamadas ao yt-dlp, comprovantes v4→v5, progresso e duplicidade |
| Reaproveitamento | Cópia independente, alteração de bytes com mesmo tamanho, troca de identidade depois da validação, origem alterada ou ausente, destino ocupado e cancelamento de cópia grande |
| ICO isolado | 1/1 PASS |
| Release Windows | Build PE x64 concluído |
| Integração nativa isolada | 14/14 PASS, incluindo confirmação explícita e progresso de reprocessamento |
| Processos independentes | 9/9 PASS em A–J, com E/F no mesmo cenário. Encerramento abrupto em A–D e falhas controladas em E–J |
| Conversão sintética | 10/10 PASS, incluindo remux, recodificação, vídeo mudo, faixas independentes, MP3 e metadados |
| MP3 real autorizado | Uma transferência somente de áudio. FFprobe, SHA-256 da origem e SHA-256 do MP3 conferidos |
| Isolamento | As quatro suítes conferiram quatro sentinelas por execução e preservaram o perfil original |
| GitHub Actions | SUCCESS. ZIP baixado com SHA-256 verificado e 15 arquivos internos conferidos. [Execução nº 16](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612) |

[Evidências, limites e cenários de homologação](docs/evidence/p04-r1-review/REPORT.md)

## Execução de desempenho P04-R2 — 09/12/2026

| Verificação | Resultado local |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter isolado | 110/110 PASS |
| ICO, integração nativa e publicação | 1/1, 14/14 e 9/9 PASS |
| Release Windows | PE x64. As quatro suítes preservaram as sentinelas e o perfil real. |
| Conversões sintéticas P04 | 10/10 PASS, incluindo remux, fontes separadas, vídeo mudo, MP3, capa e metadados |
| Política e persistência simuladas | Sem GPU dedicada, GPUs integrada e dedicada e múltiplos dispositivos. Driver incompatível, fallback sem download, cancelamento, configuração congelada e auditoria no SQLite. |
| Hardware real | Intel Quick Sync aprovado para as fontes e perfis efetivamente executados. NVENC falhou no runtime testado. AMF sem adaptador disponível. |

O GitHub Actions concluiu dependências fixadas, formatação, análise, testes Flutter, ICO, publicação NTFS, build Release e integração nativa. A conferência independente do ZIP baixado verificou o SHA-256 integral do arquivo, os 15 arquivos cobertos pelo manifesto e a arquitetura PE x64. A homologação da P04-R2 completa depende da especificação de unificação da tela inicial. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760) · [Manifesto](docs/evidence/p04-r2-performance/SHA256.json)

[Desempenho e limites](docs/evidence/p04-r2-performance/REPORT.md) · [Isolamento](docs/evidence/p04-r2-performance/isolamento.json)

## Execução integrada P04-R2 — 10/12/2026

As verificações de navegação passaram a cobrir as três seções atuais. Os ensaios de interface mantêm tema, teclas, redimensionamento, consulta de link misto, filtro com seleção preservada, configuração individual e resolução de conflitos. As interações de execução passaram de Downloads para Início. A biblioteca é testada separadamente para pesquisa, filtro e integridade.

As verificações em SQLite usam banco de teste v6 com 50 tarefas, publicações, atestações, origens e preferências. O teste verifica a migração e a limpeza pelo conteúdo preservado. As evidências dos widgets usam fontes e nomes de teste. [Resultados da integração](docs/evidence/p04-r2-unified-workspace/REPORT.md)

Dependências fixadas, formatação, análise e Release PE x64 passaram. Os resultados locais foram 117/117 Flutter, 1/1 ICO, 14/14 integração nativa, 9/9 publicação NTFS e 10/10 conversões sintéticas. O GitHub Actions compilou a candidata integrada e o ZIP baixado conferiu com seu SHA-256 e com os 15 arquivos internos do manifesto. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044) · [Resultados locais](docs/evidence/p04-r2-unified-workspace/resultados.json)

## Correções da homologação P04-R3 — 10/12/2026

A revisão cobre lista só de rascunhos, só de tarefas registradas e mista. Confere seleção sob filtro, limpeza de 49 pendências, limpeza de lote com tarefas protegidas, reconsulta, início direto, clique duplo e troca de alvo depois de autorizar a substituição. A integração nativa mantém a cobertura de consulta, conflito, reprocessamento e andamento da P04-R2. [Relatório e roteiro de homologação](docs/evidence/p04-r3-workspace-fixes/REPORT.md)

Passaram 126/126 testes Flutter, 14/14 nativos Windows, 9/9 de publicação NTFS, 10/10 conversões sintéticas e 1/1 validação do ICO. Formatação, dependências fixadas, análise e Release PE x64 passaram. Quick Sync e libx264 produziram MP4 com mídia sintética. O GitHub Actions concluiu a candidata e a conferência do ZIP validou 15 arquivos internos. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403) · [Resultados estruturados](docs/evidence/p04-r3-workspace-fixes/resultados.json)
## P04-R4 — Área de trabalho e formato Original

- Comparar o SVG, o HTML interativo e capturas de widgets em 1024 × 768, 1280 × 720 e 1920 × 1080. Verificar navegação, grupos independentes, seleção parcial e oculta, pesquisa, progresso, barra fixa e temas.
- Testar precedência de opções, migração v7 preenchida, integridade SQLite, limpeza por grupo e vínculos das tarefas legadas.
- Testar a distinção entre MP4 e Original na reserva, extensões mutáveis, cancelamento, reprocessamento, fontes sem áudio e ausência indevida de áudio. Inspecionar codecs e contêineres com FFprobe e o SHA-256 dos arquivos únicos.
- Verificar separadamente a regressão Flutter, integração nativa, ICO, publicação NTFS, conversões sintéticas e pacote do GitHub Actions. [Resultados da P04-R4](docs/evidence/p04-r4-modern-workspace-native-download/REPORT.md)
- Na revisão visual final, o proprietário confirmou os fluxos interativos do protótipo HTML. A regressão complementar verifica a flexão dos contadores, o espaçamento em três resoluções, as origens do reprocessamento e as guardas de abertura WebM e MKV. [Revisão final](docs/evidence/p04-r4-modern-workspace-native-download/REPORT.md#revisão-visual-final)
- A revisão passou com 139 testes Flutter, 15 nativos, 9 ensaios NTFS, 10 conversões sintéticas e validação do ICO. WebM e MKV sintéticos foram decodificados e as guardas de abertura foram exercitadas. O ZIP da candidata atualizada conferiu com o digest do GitHub e seu manifesto interno. [CI da candidata](https://github.com/Magayver89/MediaFlow/actions/runs/48699460305)
- Resultado registrado em Windows x64. Passaram 136 testes Flutter, 15 testes nativos, 9 ensaios NTFS, 10 cenários sintéticos e 1 teste de ICO. O GitHub Actions passou e os 15 arquivos do artefato conferiram com o manifesto interno. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821)
## Consolidação final P04-R4

- Validar a seleção recolhida de 50 e 63 itens e o lote sequencial de 50. Com HTTP 429 no quinto, verificar que os outros 49 concluem e que só uma consulta é feita para o vídeo afetado. Na transferência, preservar o parcial e iniciar o próximo item. Com bloqueio de autenticação no quinto, verificar que os 45 pendentes permanecem protegidos e só retomam por ação explícita.
- Validar exclusão de staging vazio por handle, preservação sem identidade comprovada e cancelamento com lote identificável.
- Validar inativação de mídia ausente em MP4, MP3, WebM e MKV, preservação de conteúdo alterado e nova publicação com o mesmo nome.
- Validar migração 9 sobre SQLite v8 com rollback e checagens de integridade. [Evidências](docs/evidence/p04-r4-final-corrections/REPORT.md)
- Regressão local aprovada com 160 testes Flutter, 15 nativos, 9 de publicação NTFS, 10 conversões sintéticas e 1 ICO. Build Release local PE x64. As quatro sentinelas foram conferidas nas suítes isoladas. [Resultados](docs/evidence/p04-r4-final-corrections/resultados.json)
- O CI Windows passou no commit `7033ee842863c5ca933eafac9bfcdc9fe29985a6`. O ZIP baixado, o manifesto interno, os 15 arquivos e a arquitetura PE x64 foram verificados. [CI](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127) · [Manifesto](docs/evidence/p04-r4-final-corrections/SHA256.json)

## P05 — Legendas, fila e recuperação

- As fixtures de 50 e 63 itens medem reposição imediata de vagas, ordem de despacho, conclusão fora de ordem, retenção de staging, cancelamento individual e bloqueio global. Para corrida de comandos, segurar a transação da pausa e solicitar continuação ou cancelamento.
- Os ensaios de interrupção encerram o processo filho antes e depois de renomear e confirmar. A recuperação deve exigir a trava e conservar ambiguidades. A migração v9 preenchida exercita rollback e `integrity_check`, `foreign_key_check` e WAL.
- As legendas usam fixtures de idiomas, Unicode e falha opcional. Conferir publicação em NTFS, confirmação SQLite, cópia de fluxos de áudio e vídeo e a faixa selecionável em MP4 com FFprobe.
- As suítes Unit, Icon, Publication e Native conferem as quatro sentinelas. As capturas devem conter somente widgets sintéticos. Separar medições simuladas do escalonador e testes com FFmpeg instalado. [Evidências e cobertura](docs/evidence/p05-subtitles-queue-recovery/REPORT.md)
- Rodada Windows local de 14/12/2026. Passaram 182 testes Flutter, 15 nativos, 13 de publicação NTFS e a validação do ICO. Cada suíte conferiu as quatro sentinelas e manteve o perfil real sem alteração. A verificação sintética cobriu nove conversões com FFmpeg e uma rejeição de taxa no domínio, seis casos do modo Original e três verificações de legenda com FFmpeg/FFprobe. [Resultados estruturados](docs/evidence/p05-subtitles-queue-recovery/resultados.json)
- O runner Windows aprovou a regressão e o Release do commit `d6fd998e8702222027b2a55f74e4018aa4598ea8`. A conferência do arquivo baixado validou o SHA-256 do ZIP, o manifesto interno, os 15 arquivos e a arquitetura PE x64. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037) · [Manifesto](docs/evidence/p05-subtitles-queue-recovery/SHA256.json)

## P05-R1 — Proteção global de publicações incertas

- Com uma confirmação SQLite interrompida e conteúdo ambíguo no lote A, a P05 de referência executou o lote B até `done`. A nova regressão exige bloqueio, zero chamadas aos motores nesse cenário e preservação dos IDs, das origens e do conteúdo encontrado.
- Oito testes adicionais cobrem os dois lotes, a tarefa individual, a consulta de formatos do início, o reprocessamento com origem atestada, intenções legadas e de legenda, a trava ocupada e a retomada explícita após confirmação comprovável.
- Em 14/12/2026, passaram 190 testes Flutter, 15 nativos, 13 de publicação e recuperação NTFS e a validação do ICO. O Release local é PE x64. Houve nove conversões sintéticas com FFmpeg, uma rejeição de taxa MP3, seis ensaios do modo Original e três ensaios de legenda. As quatro sentinelas permaneceram iguais nas quatro suítes. [Resultados](docs/evidence/p05-r1-review/resultados.json)
- O GitHub Actions aprovou o commit `035e807c8fc0dc87665b590c94f20bb28e65e58c`. A conferência após download verificou os 15 arquivos do Release PE x64 e as seis capturas PNG em um artefato separado. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642) · [Manifesto](docs/evidence/p05-r1-review/SHA256.json)

## P06-R1 — Regressão e laboratórios

Os ensaios da revisão usam diretórios isolados e dados sintéticos. Os casos novos verificam a projeção do diagnóstico, o espelho de eventos da fila, a limpeza por identidade, o manifesto do aplicativo e a leitura do esquema com WAL. Os laboratórios Windows exercitam o pacote completo, a saúde e a restauração. [Resultados da revisão](docs/evidence/p06-r1-completion/REPORT.md)

Foram executados 204 testes Flutter, 16 nativos Windows, 13 ensaios NTFS e 1 validação do ICO. As quatro sentinelas permaneceram iguais em cada suíte. Houve 10 verificações de conversão e bitrate, 6 do modo Original e 3 de legendas. A evidência lista as capturas sintéticas e as lacunas da matriz de recuperação e de interface. [Resultados estruturados](docs/evidence/p06-r1-completion/resultados.json) · [Roteiro de aceite](docs/evidence/p06-r1-completion/ACCEPTANCE.md)

## P06-R2 — Identidade, confirmação operacional e recuperação

Usar perfis Firefox sintéticos, DPAPI, SQLite temporário, HTTP simulado e estado persistido. Verificar perfil original, substituição, referência legada, junction, reautorização de lote, registros legados de miniaturas e redirecionamentos. O laboratório de atualização compila versões de teste e encerra o trabalhador com Job Objects nos pontos duráveis. O laboratório SQLite cobre o ponto G com migração sintética e um processo interrompido antes do commit. As capturas usam apenas widgets e dados de teste. [Resultados e limites](docs/evidence/p06-r2-final-gates/REPORT.md)

O laboratório de evolução usa o atualizador do aplicativo e uma candidata Windows x64 compilada em cópia com migração sintética v15. Verifica ativação a partir de v14, abertura pelo lançador anterior, falha de migração e encerramento após a abertura do journal de rollback do SQLite. Uma gravação posterior à ativação continua no banco selecionado quando o rollback binário incompatível é recusado. [Matriz A–J](docs/evidence/p06-r2-final-gates/MATRIX.md)

## P06-R3 — Motores e matriz visual

Executar `scripts/test-p06-r3-engines.ps1` sobre o host Windows x64 compilado. A fixture funciona sob Job Objects, usa um diretório NTFS e interrompe a gravação registrada, a transação de ativação e o período após o commit. Conferir a proteção sob outra instância, a publicação incerta, o par FFmpeg/FFprobe, as quatro sentinelas e a recuperação idempotente. Reexecutar A–J e a evolução SQLite em suítes próprias. A integração Flutter renderiza somente widgets com dados sintéticos e verifica diálogos, contraste, foco e estados em 1024 × 768, 1280 × 720 e 1920 × 1080. [Evidências](docs/evidence/p06-r3-acceptance/REPORT.md)

O CI final passou com 254 testes Flutter, 18 nativos, 13 ensaios NTFS e 1 validação ICO. A execução também confirmou nove interrupções dos motores, A–J, três cenários de evolução SQLite e 252 capturas. A regressão externa local com FFmpeg e FFprobe atestados executou 10 testes de conversão e bitrate, 6 do modo Original e 3 de legendas, todos com dados sintéticos. [CI](https://github.com/Magayver89/MediaFlow/actions/runs/49578716090) · [Resultados estruturados](docs/evidence/p06-r3-acceptance/resultados.json)

## P07 — Consultas múltiplas e integração Windows

Testar deduplicação por escopo, revisão explícita, falhas individuais e bloqueios globais. Injetar eventos sintéticos de clipboard, com asserções de opt-in, normalização, descarte e preservação de rascunho. Usar o runner Windows isolado para registrar e remover a bandeja e confirmar as travas com a janela oculta. A evolução SQLite v14 → v15 valida os defaults, reabertura, integridade e preservação do lote. O laboratório de atualização P06 executa a evolução v15 → v16 sintética.

A matriz P07 contém 16 estados por tema e resolução. Os registros de bandeja e notificações nativas são comprovados por eventos. As representações visuais usam widgets com dados de teste. [Relatório e resultados](docs/evidence/p07-usability-tray-notifications/REPORT.md)

A regressão local da P07 passou com 263 testes Flutter, 21 nativos Windows, 13 ensaios NTFS, nove interrupções de motores, A–J, três evoluções integradas de esquema e 1 validação ICO. Os ensaios sintéticos verificaram 10 casos de conversão e bitrate, seis do modo Original e três de legendas. A integração produziu 144 capturas P07 e preservou as 252 capturas da matriz P06. [Resultados](docs/evidence/p07-usability-tray-notifications/resultados.json)

O CI Windows passou no commit `431822fddafc4d0bebb31bba6710ec21539bfe36`. A inspeção dos ZIPs baixados conferiu o PE x64, o hash da DLL Release, o inventário de 15 membros e as 144 capturas da P07. [CI](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301) · [Manifesto](docs/evidence/p07-usability-tray-notifications/SHA256.json)

## P08 — Distribuição e primeira configuração

Os casos Flutter cobrem a espera pela abertura do banco, o adiamento da configuração inicial e a supressão na abertura provisória. A inspeção do ZIP chama o parser usado pelo atualizador e confere ambos os manifestos. A compilação do setup de laboratório comprova geração do pacote e deixa os ensaios nativos de instalação para o ambiente isolado. [Relatório](docs/evidence/p08-distribution-release/REPORT.md) · [Aceite](docs/evidence/p08-distribution-release/ACCEPTANCE.md)

Passaram 274 testes Flutter, 21 testes nativos, 13 ensaios NTFS e a validação ICO. A matriz nova produziu nove capturas sintéticas. O ZIP candidato confirmou a primeira abertura e a saída normal em perfil descartável, com SQLite 15 íntegro. O laboratório de instalação nativa em Windows limpo permanece pendente. [Resultados](docs/evidence/p08-distribution-release/resultados.json)
