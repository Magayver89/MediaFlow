# Memória do projeto

## 06/12/2026 — baseline
- Nome MediaFlow e conceito visual índigo/ciano aprovados; versão planejada 1.0.0.
- Flutter Desktop/Dart Windows x64 escolhido em vez de Delphi; SQLite para fila/histórico e ID YouTube.
- Downloads individuais e playlists com seleção; criar subpasta pelo título da playlist; não numerar nem adicionar ID ao arquivo. Título original + extensão, sujeito às restrições Windows.
- MP4, original/alta/média/baixa (máximo disponível/1080/720/480); MP3 com taxas selecionáveis. Conversão local após download; metadados/capa quando disponíveis.
- Aprovadas as sugestões finais de clipboard, múltiplos links, qualidade individual, filas configuráveis, recuperação, preservação da origem, conflitos sem sobrescrita, reutilização, notificações, bandeja, instalador/portátil e gratuidade sem anúncios.
- Legendas opcionais, oficiais/automáticas, idiomas, SRT/VTT, separadas/incorporadas; desativadas inicialmente.
- Log do Stacher mostrou sessão inválida, verificação de robô e retries repetidos; evitar misturar modos de cookies, classificar falha e pausar. Não há confirmação de que o motor de conversão chegou a executar.
- Repositório privado Magayver89/MediaFlow, branch main. Acesso de escrita confirmado.
- Propostas técnicas iniciais: Riverpod, Inno Setup, esquema SQLite e detalhes de arquitetura. Validar SDK, dependências, licenças e compatibilidade; decisões podem ser revisadas sem modificar escopo.
- Nenhum código Flutter ou teste executado nesta etapa. Marca comercial e acesso real ao YouTube não validados.

## 07/12/2026 — P01

- Windows 11 x64 com Flutter 3.44.0 estável e Dart 3.12.0. As versões diretas e a resolução foram fixadas no `pubspec.yaml` e no `pubspec.lock`. O runner usa a versão interna 0.1.0+1 para o bootstrap.
- Aparência persistida em um arquivo local por usuário, atrás de uma interface de domínio. O aplicativo guarda apenas o modo de tema. A avaliação do adaptador `SharedPreferencesAsync` para Windows identificou perda do sinal de falha ao gravar e uma dependência transitiva que exigia links simbólicos. A solução final com Dart IO elimina ambos no bootstrap. [Decisão técnica](docs/decisions/0001-bootstrap-flutter-windows.md).
- O ICO é produzido a partir do SVG aprovado com o rasterizador Flutter, incorporado pelo runner como recurso e mantido fora do Git. O arquivo gerado localmente foi verificado como ICO de nove resoluções.
- O Visual Studio com a carga de trabalho de C++ está ausente. O build release e a integração nativa foram tentados e ficaram bloqueados antes da compilação. O workflow foi configurado e segue sem execução confirmada. [Evidências](docs/evidence/p01-bootstrap/README.md).
- P01 implementada e aguardando validação nativa e aceite. A P02 permanece aguardando revisão e aprovação da P01.

## 08/12/2026 — P01-R1

- Visual Studio Community 2026 18.12.1 e Windows SDK 10.0.26100.0 reconhecidos pelo Flutter Doctor. Homologação Windows Debug e Release aprovada pelo proprietário, com inicialização nativa, identidade visual aprovada e 9/9 cenários manuais.
- O Release homologado está associado ao commit `836e8058e7b2b742b5eb430967c049d6ea7b2512`. A inspeção direta confirmou o SHA-256 fornecido, PE x64, versão `0.1.0+1`, nove quadros de ícone e SVG preservado.
- Formatação, análise, testes Flutter, geração do ICO e integração Windows executados pelo agente nesta rodada. O workflow original foi conferido no GitHub Actions.
- O CI publicou o artefato `MediaFlow-Windows-x64-P01` com o diretório Release e um manifesto SHA-256 do build. O SHA-256 do ZIP foi registrado pelo próprio GitHub Actions. [Execução de publicação](https://github.com/Magayver89/MediaFlow/actions/runs/47979572876).
- **P01-R1 APPROVED — READY FOR P02.** A autorização expressa do proprietário é necessária para iniciar a P02. [Relatório e evidências da P01-R1](docs/evidence/p01-r1-native-validation/REPORT.md).

## 08/12/2026 — P02

- Implementação autorizada com base em `638606ab24e065532e56711d3b8bb366c907cc96`. Identidade e preferência de tema da P01 preservadas.
- O pin `sqlite3` 3.5.2 mantém compatibilidade com `meta` 1.18.0 do Flutter 3.44.0. O SQLite reportou 3.53.4. Migração 1 usa WAL, chaves estrangeiras e índice parcial único para duplicidade ativa. [SQLite e diretórios de dados](docs/decisions/0002-sqlite-and-data-directories.md)
- O host Windows instala processos no Job Object a partir da criação e acompanha o aplicativo pai. [Execução de processos](docs/decisions/0003-windows-process-runner.md)
- Testes de versão confirmaram yt-dlp 2026.12.06, FFmpeg e FFprobe 9.1 Essentials e Deno 2.9.8. Os motores são externos ao pacote. [Descoberta e licenças](docs/decisions/0004-engine-discovery-and-diagnostics.md)
- **P02 READY FOR REVIEW.** O GitHub Actions validou o commit de implementação e publicou o pacote Release. A próxima fase depende da revisão e aprovação formal da P02. [Evidências](docs/evidence/p02-infrastructure/REPORT.md)

## 08/12/2026 — P02-R1

- O parecer técnico favorável se refere ao commit `ad25575951aef306a35d83ca8d18bacbe39ae0dc`. A abertura do aplicativo inicia SQLite e migrações em isolate. As chamadas simultâneas no mesmo serviço compartilham a abertura, e o diagnóstico pode repetir a verificação. A recuperação da fila é uma operação separada, reservada para a P05 com propriedade exclusiva. [Decisão SQLite](docs/decisions/0002-sqlite-and-data-directories.md)
- **P03:** consultar playlists grandes com captura incremental de JSON, limites de memória e indicação de respostas incompletas, sem truncamento silencioso. Preservar metadados quando a resposta simplificada omitir campos e tratar vídeos indisponíveis e itens sem ID. Detectar aliases físicos e colisões no Windows e conservar títulos originais, sem numeração ou ID no nome dos arquivos.
- **P05:** exigir propriedade exclusiva da fila antes de recuperar e reconciliar SQLite com os arquivos físicos. Persistir legendas independentemente de artefatos MP4 ou MP3. Evoluir o esquema com novas migrações versionadas e preservar a inicial.
- **P02-R1 APPROVED — READY FOR P03.** A regressão local e o GitHub Actions passaram no commit `613f5d291c45816b065fb67417c6c0e4997a3340`. O proprietário confirmou 11/11 cenários manuais e autorizou a P03 a partir de `874f1a567738338cfec488cd648ce13467789d86`. A comparação entre os commits apresentou apenas alterações documentais. [Relatório P02-R1](docs/evidence/p02-r1-review/REPORT.md) · [Registro do aceite](docs/evidence/p03-metadata-and-playlists/REPORT.md#aceite-da-p02-r1)

## 08/12/2026 — P03

- A consulta divide links mistos entre vídeo e playlist. O yt-dlp usa consultas planas de playlists e consulta detalhada do vídeo sob demanda. Falhas globais têm mensagens próprias e aguardam ação do usuário. Os limites são 24 MiB de stdout, 64 KiB de diagnóstico, 20.000 posições e dois minutos por padrão.
- A migração 2 preserva a migração inicial e adiciona metadados complementares, posições sem ID e detalhes do planejamento. O índice de tarefas ativas continua protegendo a identidade de vídeo, perfil e destino.
- A confirmação revalida a prévia, preserva os arquivos existentes e registra a tarefa sem executá-la. O compartilhamento físico da fila e a reconciliação continuam previstos para a P05. [Decisão P03](docs/decisions/0005-catalog-and-planning.md)
- A primeira rodada de teste de navegação aplicou a migração 2 ao banco do perfil local. As três tabelas novas estavam vazias na inspeção somente leitura. A suíte agora injeta provedores de destino e fila nas verificações de interface.
- **P03 READY FOR REVIEW.** O build e as suítes Windows passaram localmente e no GitHub Actions. As consultas autorizadas retornaram um vídeo e uma playlist de 50 itens. A publicação foi feita como artefato do workflow. A P04 aguarda autorização formal. [Relatório da P03](docs/evidence/p03-metadata-and-playlists/REPORT.md)

## 08/12/2026 — P03-R1

- A revisão toma `c1fcacd7f826ac391a0aabf196d485d5835f3a9c` como referência. A execução anterior do CI validou `6cd6b9dbf136b99c4029ece920ad3a958a3b2b60`. Entre eles só houve mudanças documentais.
- Índices delimitam lacunas internas. A contagem extraída e o total da playlist são independentes. Quando a última posição conhecida não está coberta, o resultado é recusado.
- A migração 3 acrescenta atestações opcionais. Um arquivo com estrutura válida e vínculo histórico sem comprovação tem identidade desconhecida. As decisões de substituição e reaproveitamento conservam a observação usada na confirmação.
- As suítes e capturas usam perfis temporários e comparam tamanho, presença e SHA-256 das sentinelas e dos arquivos reais antes e depois. Os gates de publicação e reconciliação ficam para a P04. [ADR](docs/decisions/0006-p03-r1-artifact-integrity.md)
- **P03-R1 READY FOR ACCEPTANCE.** A execução nº 12 do GitHub Actions publicou o Release Windows x64 validado. A homologação manual aguarda o proprietário. Os caminhos foram exercitados em NTFS local. A cobertura UNC foi sintática. [Evidências](docs/evidence/p03-r1-review/REPORT.md)

## 08/12/2026 — Aceite da P03-R1 e execução da P04

- O proprietário confirmou 17/17 cenários da P03-R1, incluindo uma consulta real de 50 itens e o registro de 50 tarefas. A candidata de implementação foi `f69cfdae0ad9493b2875033e1e56e8e42f3e91c9`; a referência que abriu a P04 foi `166df55cc777b9ed6aec2c990013ffcafd335f32`, com diferenças documentais. [Aceite da P03-R1](docs/evidence/p04-download-and-conversion/REPORT.md#aceite-da-p03-r1)
- A P04 usa os motores externos já configuráveis e mantém o arquivo de dependências. A migração 4 adiciona estado de execução, intenção persistente, proprietários de caminho e substituições. A fila exige confirmação explícita e a integração usa bancos temporários.
- A publicação da P04 exige NTFS em unidade local fixa. O staging guarda a mídia anterior nas substituições e preserva evidências de estado incerto. A recuperação depende da propriedade exclusiva e da reconciliação previstas para a P05. [ADR 0007](docs/decisions/0007-p04-execution-and-publication.md)
- Registrar para a P07 controles fixos durante a rolagem, qualidade por cartão, duração acumulada da seleção e melhor aproveitamento da largura. [Backlog](TASKS.md)
- **P04 READY FOR REVIEW.** A candidata `eb717ebb604c4a4b67e6ce5c0f213015ee2349e5` passou na regressão e publicou o artefato Windows x64. O agente revalidou o ZIP e os 15 arquivos de seu manifesto. A homologação manual da P04 aguarda o proprietário. [CI nº 14](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911) · [Manifesto](docs/evidence/p04-download-and-conversion/SHA256.json)

## 08/12/2026 — P04-R1

- A migração 5 guarda apenas comprovantes de origens completas e os vínculos entre tentativas. Reprocessamento explícito usa cópias novas das faixas existentes e funciona sem yt-dlp. Os dados da versão 4 permanecem disponíveis; tentativas sem comprovante exigem novo planejamento.
- A publicação usa handles e operação sem sobrescrita. Um estado incerto conserva intenção, mídia de staging e backup para reconciliação. Encerramento abrupto do processo e falha de transação são cobertos por verificações separadas. [ADR 0008](docs/decisions/0008-p04-r1-source-provenance.md)
- A exposição confirmada ocorreu na captura registrada pela automação no chat anterior. A inspeção sanitizada cobre os commits da P04, as capturas versionadas, os manifestos, o ZIP baixado e os logs locais retidos. As evidências da revisão vêm dos widgets de teste. O proprietário autorizou auxílio corretivo em tarefa separada. [Revisão de privacidade](docs/evidence/p04-r1-review/REPORT.md#privacidade)
- **P04-R1 READY FOR ACCEPTANCE.** A candidata `df718b510732c435576b90c7445e4f3b1522a4ec` passou no CI Windows. O ZIP hospedado e os 15 arquivos cobertos pelo manifesto foram conferidos após o download. A P05 aguarda aceite formal. [CI nº 16](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612) · [Manifesto](docs/evidence/p04-r1-review/SHA256.json)

## 09/12/2026 — Complemento de desempenho P04-R2

- O proprietário mediu codificação sintética em saída NUL. O agente mediu também MP4, decodificação e pipeline com origem local. A Iris Plus passou com Quick Sync. A GeForce MX250 apresentou incompatibilidade entre o runtime requisitado pelo FFmpeg e o driver disponível. AMD fica sem homologação por ausência do adaptador.
- O diagnóstico D3D11VA validou a decodificação VP9 neste ambiente e falhou em AV1. A aplicação mantém decodificação em CPU como caminho comum. A sonda curta é repetida quando o caminho, tamanho ou data do motor, perfil ou resolução mudam dentro da seleção.
- A migração 6 preserva as migrações existentes, guarda uma configuração padrão e congela as preferências na aquisição da tarefa. O histórico registra o encoder e as falhas. A proposta de unificação da tela inicial aguarda a especificação separada solicitada ao proprietário. [ADR 0009](docs/decisions/0009-p04-r2-encoder-selection.md) · [Medições](docs/evidence/p04-r2-performance/REPORT.md)
- **P04-R2 BLOCKED.** O pacote de desempenho de `d5c14a9b45b9305d7c2f810910984111ff66a3bc` passou no CI Windows x64. O ZIP e os 15 arquivos do manifesto foram conferidos após o download. [Artefato](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760/artifacts/16360191736) · [Manifesto](docs/evidence/p04-r2-performance/SHA256.json)

## 10/12/2026 — Integração da interface P04-R2

- A especificação separada chegou com autorização do proprietário em `bcfec66e48cc539a967e1e90b9b622e715c51fb0`. Início integra consultas, saídas, prévia, autorização e progresso. Downloads é a biblioteca local. A verificação de arquivo antecede a abertura pelo Windows.
- A migração 7 mantém a lista de trabalho separada do histórico. Tarefas anteriores precisam de autorização explícita. O controlador preserva os IDs autorizados durante a navegação e a limpeza da lista preserva as tarefas e evidências de publicação. [ADR 0010](docs/decisions/0010-p04-r2-unified-workspace.md)
- O serviço conserva a sonda de hardware entre lotes quando executáveis, inventário, perfil e resolução continuam válidos. As evidências de desempenho anteriores permanecem como referência independente. [Relatório integrado](docs/evidence/p04-r2-unified-workspace/REPORT.md)
- **P04-R2 READY FOR ACCEPTANCE.** O commit integrado `cc6cc851ee9e113b9c20b0c7c63012b0d8887fa9` tem a mesma árvore conferida localmente. O Windows x64 do GitHub Actions passou e os 15 arquivos do ZIP foram conferidos. A homologação manual e a autorização da P05 estão pendentes. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044) · [Manifesto](docs/evidence/p04-r2-unified-workspace/SHA256.json)

## 10/12/2026 — Correções da homologação P04-R3

- A homologação da candidata unificada identificou falhas de seleção, limpeza, início e alinhamento. A P04-R3 reúne os controles de seleção, usa o clique como autorização explícita e mantém decisões específicas para conflitos.
- A tabela de visibilidade existente permite ocultar tarefas ainda sem autorização. A reconsulta recupera os registros pendentes. A limpeza preserva a execução, o lote autorizado e as publicações incertas. As migrações 1 a 7 foram mantidas.
- A substituição no início direto exige nova decisão vinculada à observação. O planejador revalida o conjunto e a publicação repete as garantias NTFS. [Relatório da P04-R3](docs/evidence/p04-r3-workspace-fixes/REPORT.md)
- **P04-R3 READY FOR ACCEPTANCE.** A árvore validada localmente foi publicada em `a354c9259f85b77cda0f869a9656953daf883b5c`. O GitHub Actions compilou o Release PE x64 e o ZIP e seus 15 arquivos conferiram com o manifesto. As capturas geradas pelos widgets ficaram locais pela regra de versionamento aplicada pela revisão automática. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403) · [Manifesto](docs/evidence/p04-r3-workspace-fixes/SHA256.json)
## 10/12/2026 — P04-R4

- Contrato visual obtido em `3233abbef1670af640a284a1a7c7e3992d3b9b98`. A expansão fica na sessão da área de trabalho. A lista, seleção de rascunhos e preferências da playlist são persistidas.
- O formato Original mantém a extensão planejada, valida as faixas e reaproveita as garantias de publicação anteriores. O contrato inicial aceita faixas HTTPS diretas e combinações de codecs suportadas pela implementação. [ADR 0011](docs/decisions/0011-p04-r4-native-output-and-grouped-workspace.md)
- Os arquivos do protótipo foram confirmados na árvore local. A abertura de `file://` foi barrada pelo navegador desta sessão. [Evidências da P04-R4](docs/evidence/p04-r4-modern-workspace-native-download/REPORT.md)
- Na revisão final, o proprietário confirmou os fluxos do protótipo no navegador normal do Windows. Essa confirmação encerra o impedimento da referência interativa. A homologação manual da candidata permanece pendente.
- **P04-R4 READY FOR ACCEPTANCE.** A candidata com os ajustes visuais passou no CI no commit `ee5bb85b9eadd9b309058d8cd3330a0009ae932e`. O ZIP e os 15 arquivos do pacote foram conferidos. A homologação manual continua com o proprietário. [Manifesto](docs/evidence/p04-r4-modern-workspace-native-download/SHA256.json)
- O commit de código `bcd65d1aabd256a8ccee4f63f251ba2323d48b29` passou no CI. O ZIP e os 15 arquivos foram verificados. A candidata inicial aguardava a conferência interativa do protótipo. [Manifesto](docs/evidence/p04-r4-modern-workspace-native-download/SHA256.json)
## Consolidação final P04-R4

- Nenhum limite de cinco foi encontrado. O executor anterior podia parar no primeiro bloqueio global e perder os IDs autorizados que só existiam em memória. O motivo do episódio no perfil do proprietário segue sem evidência direta.
- A orientação final do proprietário classifica HTTP 429 por vídeo. A tentativa afetada é registrada, sem repetição automática, e o executor segue com o próximo vídeo autorizado. Autenticação e verificação humana continuam pausando o lote.
- A migração 9 registra autorizações, invalidação por ausência confirmada e identidade de staging. A manutenção conserva pastas antigas sem identidade registrada. [ADR 0012](docs/decisions/0012-p04-r4-queue-and-media-maintenance.md)
- No Windows Server 2022, o acesso de exclusão é solicitado após a publicação, com reabertura e reconfirmação de identidade sob os ancestrais protegidos. O CI instala a mesma versão Flutter usando o extrator do Windows quando o runner não dispõe de unzip.
- **P04-R4 READY FOR ACCEPTANCE.** O CI compilou `7033ee842863c5ca933eafac9bfcdc9fe29985a6`. O ZIP e os 15 arquivos conferiram com os manifestos. A homologação manual permanece pendente. [CI](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127) · [Relatório](docs/evidence/p04-r4-final-corrections/REPORT.md)

## 11/12/2026 — Aceite P04 e autorização P05
- Proprietário aprovou formalmente a P04-R4 final (sete cenários) e autorizou iniciar P05. Candidata `7033ee8`, base documental `5aff6af`. [Aceite](docs/evidence/p04-r4-final-corrections/ACCEPTANCE.md).
- P05: preservar layout; botão único Iniciar/Pausar/Continuar, Parar independente; percentual por playlist = sucessos/total autorizado congelado, destaque numérico mesmo recolhida; preservar barras individuais. [Contrato](docs/design/p05/README.md). Referência HTML/SVG publicada; validação interativa pendente. Em futuros ajustes visuais, aprovar protótipo e publicar referência no início da fase.

## 13/12/2026 — Execução P05

- Fetch confirmado pelo proprietário. `main` ficou na referência publicada `8c7813da12aa668feb41b743646cbac5d57f0a4a` antes da implementação. A janela do GitHub Desktop não pôde ser ativada pela sessão. O protótipo foi conferido via HTTP local restrito aos arquivos públicos após o navegador bloquear a abertura local direta.
- A autorização e os planos novos são gravados na mesma transação. A fila separa vagas de transferência e de processamento, limita staging e conserva os limites do lote. Hardware e Automático usam uma vaga de processamento por falta de prova de múltiplas sessões. CPU explícita usa até metade dos processadores lógicos, dentro do limite solicitado.
- As migrações 10, 11 e 12 acrescentam controles duráveis, legendas e atestações de transferências parciais. O arquivo parcial só pode ser anexado mediante SHA-256, identidade física, identidade de staging, comprimento e ETag forte comprovados. Interrupções abruptas antes da prova e representações sem garantia preservam o arquivo para revisão.
- A revisão independente encontrou inversão na obtenção de recursos de processamento, janelas de pausa/cancelamento e necessidade de verificar blocos antes de cada solicitação. A revisão de segurança encontrou uma lacuna de atestação após fechar o handle escritor, conflito entre legenda lateral e faixa incorporada e propagação de falhas opcionais após confirmar mídia. A revisão visual apontou mistura de contadores entre lotes, contraste de Parar e bloqueio de Pausar durante consulta. [Relatório](docs/evidence/p05-subtitles-queue-recovery/REPORT.md) · [Decisão técnica](docs/decisions/0013-p05-queue-subtitles-recovery.md)

## 14/12/2026 — Candidata P05

- **P05 READY FOR ACCEPTANCE.** O GitHub Actions compilou `d6fd998e8702222027b2a55f74e4018aa4598ea8`. O ZIP e os 15 arquivos foram conferidos e a homologação manual permanece pendente. O credenciador Git do terminal não autenticou em modo não interativo. O conector GitHub publicou a árvore validada com avanço normal de `main`, e as referências locais foram sincronizadas com o mesmo objeto de commit. [CI](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037) · [Relatório](docs/evidence/p05-subtitles-queue-recovery/REPORT.md)

## 14/12/2026 — Revisão P05-R1

- O GitHub Desktop concluiu `Fetch origin`. `main` e `origin/main` estavam limpas e alinhadas em `d32221b4df77f7eda7ff85e287e736c9af3c4ea4`.
- A reprodução em SQLite e NTFS isolados confirmou que a proteção restrita à associação do lote permitia executar o lote B. O perfil passa a usar o mesmo predicado de publicação incerta para mídia e legendas, com tentativa de reconciliação sob a trava antes de despachar. A regra alcança registros sem lote. Um registro legado com provas insuficientes permanece protegido.
- A execução individual, o reprocessamento, a consulta de formatos do início e as operações exclusivas de legenda usam a proteção. O escalonador continua interrompendo novos despachos ao detectar incerteza durante a execução. As migrações 1–12 e as referências visuais permanecem idênticas. [ADR 0013](docs/decisions/0013-p05-queue-subtitles-recovery.md) · [Evidências da revisão](docs/evidence/p05-r1-review/REPORT.md)
- **P05-R1 READY FOR ACCEPTANCE.** O CI Windows aprovou `035e807c8fc0dc87665b590c94f20bb28e65e58c`. O pacote e o artefato visual foram baixados e conferidos. O proprietário ainda precisa homologar a candidata. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642) · [Roteiro](docs/evidence/p05-r1-review/ACCEPTANCE.md)

## 14/12/2026 — Aceite P05-R1 e autorização P06
- Proprietário confirmou os 17 cenários e aprovou formalmente a P05-R1. P06 autorizada, incluindo referências visuais. [Aceite](docs/evidence/p05-r1-review/OWNER-ACCEPTANCE.md). Base `09cce1d`, Release `035e807`.
- P06 concentra autenticação opcional, diagnóstico/logs e atualização verificável de motores/app. Preservar P05-R1, inclusive bloqueio global de publicação incerta. Referência proposta em [docs/design/p06](docs/design/p06/README.md); validação interativa pendente. Fetch origin pelo GitHub Desktop antes de implementar. P07 bloqueada.

## 14/12/2026 — Implementação e revisão P06

- `main` foi sincronizada pelo GitHub Desktop no SHA `b1fe517c3f3c46116bb97ffe1664c83b695982b9`. O protótipo foi conferido por HTTP estático em loopback, com arquivos públicos de design e marca.
- As revisões independentes identificaram a corrida na autorização da fonte, o prazo misto de HTTP 429, a limpeza de cópia privada e a necessidade de atestar dependências de processos. As mudanças correspondentes e as ressalvas estão nas evidências da execução.
- O Firefox usa o mecanismo autorizado do yt-dlp e a cópia do arquivo Netscape tem registro de identidade NTFS anterior à escrita. O conjunto FFmpeg/FFprobe usa uma única seleção transacional e o verificador do yt-dlp exige a assinatura oficial do manifesto.
- **P06 BLOCKED.** Permanecem gates de entrega, inclusive a ativação do aplicativo completo, saúde, rollback e compatibilidade de esquema. [ADR 0014](docs/decisions/0014-p06-access-logging-managed-updates.md) · [Evidências](docs/evidence/p06-auth-diagnostics-updates/REPORT.md).

## 15/12/2026 — Base P06-R1

- O GitHub Desktop concluiu Fetch em `main`. A árvore inicial estava limpa e alinhada com `origin/main` em `34b8901ab72cbbc7331c39ac7c4d17460d7b3eef`.
- O CI da implementação inicial passou. O ZIP PE x64, os 15 membros do manifesto e as 11 capturas foram baixados e conferidos. Esse run comprova a base publicada. [CI P06](https://github.com/Magayver89/MediaFlow/actions/runs/49454686710)
- A migração 14 mantém 1–13 e acrescenta eventos técnicos da fila e provas de motores. O atualizador usa seleção de pacote lado a lado, saúde local e diário separado. [ADR 0015](docs/decisions/0015-p06-r1-application-activation.md) · [Evidências](docs/evidence/p06-r1-completion/REPORT.md)
- O laboratório Windows confirmou saúde, abertura da versão selecionada, rollback da primeira atualização e rollback entre versões gerenciadas. A recuperação de staging preservou um arquivo desconhecido após o encerramento do gravador. O ensaio v13 comprovou a recusa de esquema com o hash do banco preservado. **P06-R1 BLOCKED.** [Roteiro de homologação](docs/evidence/p06-r1-completion/ACCEPTANCE.md)

## 15/12/2026 — P06-R2

- GitHub Desktop confirmou `main` e `origin/main` em `51a39de33a8d42387708bcd0266ff28bc94b3181` com árvore limpa. Foram conferidos os 15 arquivos do Release PE x64 e as 15 capturas do CI da R1. [CI da R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774)
- A referência Firefox usa identidade NTFS protegida por DPAPI. A política de miniaturas cobre as rotas de catálogo, SQLite, interface e capa. A atualização só confirma a seleção após a abertura operacional. O ensaio de evolução de esquema usa uma cópia sintética e registra as limitações da produção. [ADR 0016](docs/decisions/0016-p06-r2-operational-activation.md) · [Evidências](docs/evidence/p06-r2-final-gates/REPORT.md)
- O proprietário manteve a evolução de esquema em produção como critério de aceite. O diário passou a selecionar o pacote e o banco evoluído em transação. A fixture v15 existe em uma cópia temporária do projeto. O rollback incompatível preserva o banco ativo com as gravações posteriores.
- O CI da R2 passou em `38ddad6cc530e2ee6f1a1a2c75568a489f4a339a`. Foram conferidos os 15 arquivos do Release, os dois executáveis PE x64 e os 27 PNGs sintéticos. A matriz visual e os ensaios negativos restantes dos motores mantêm o status **P06-R2 BLOCKED**. [CI da R2](https://github.com/Magayver89/MediaFlow/actions/runs/49555838250) · [Manifesto](docs/evidence/p06-r2-final-gates/SHA256.json)

## 15/12/2026 — P06-R3

- Uma captura automática da sincronização R2 exibiu outra janela. A auditoria de projeto e artefatos está delimitada às superfícies verificadas. A regra permanente em AGENTS.md proíbe capturar desktop e janelas externas. O GitHub Desktop foi usado somente pelo texto da interface e a sincronização foi comprovada via Git. As capturas do produto usam somente widgets sintéticos. [Evidências](docs/evidence/p06-r3-acceptance/PRIVACIDADE.md)
- A restauração manual consome a prova do ciclo no mesmo commit que grava o histórico. Quando um perfil legado conserva uma prova órfã, a primeira ativação a substitui pela origem recém-atestada. A restauração de FFmpeg e FFprobe verifica os dois membros antes de sondar qualquer um deles.
- **P06-R3 READY FOR ACCEPTANCE.** O CI Windows compilou `a6c69322e786cf32a528e12a1a839fffaa508b4a`. Os ZIPs, o manifesto interno, os dois executáveis PE x64 e as 252 capturas foram conferidos. As duas falhas transitórias anteriores foram tratadas nos laboratórios, que agora aguardam a liberação da trava na migração e observam a saída do trabalhador dos motores. A P07 aguarda a homologação formal. [CI final](https://github.com/Magayver89/MediaFlow/actions/runs/49578716090) · [Relatório](docs/evidence/p06-r3-acceptance/REPORT.md)

## 15/12/2026 — Aceite P06-R3 e autorização P07
- Proprietário confirmou os 16 cenários de homologação e autorizou P07, incluindo referências visuais. [Aceite](docs/evidence/p06-r3-acceptance/OWNER-ACCEPTANCE.md). Base documental `2ad663d`, candidata `a6c6932`.
- P07: múltiplos links, clipboard opt-in, bandeja, notificações e acabamento restrito. Propostas: três preferências desativadas por padrão; nenhuma consulta/download automático, nenhum autostart, saída segura, duração conhecida da seleção e atalhos locais. [Contrato visual](docs/design/p07/README.md). Conferência interativa pendente; nenhuma alteração executável neste registro. Preservar AGENTS.md e protocolo P06; P08 bloqueada.

## 15/12/2026 — Implementação P07

- GitHub Desktop sincronizou `main` em `0fe2ac0` com árvore limpa. O protótipo passou em cinco grupos de interações no Edge isolado, com HTTP temporário em `127.0.0.1` limitado a dois arquivos públicos.
- A migração 15 introduz as preferências desktop e preserva o histórico das migrações 1–14. A v16 sintética do laboratório P06 mantém o ensaio de evolução e interrupção.
- O byte 3 de `execution.lock` coordena consentimento e monitor exclusivo de clipboard. A saída mantém os bytes 0–1 até o fechamento real; a abertura provisionada pela P06 habilita a integração somente após a confirmação operacional. [ADR 0017](docs/decisions/0017-p07-desktop-integration.md)
- A revisão independente produziu correções de exclusividade, fechamento, notificação, contraste e teste. [Pareceres](docs/evidence/p07-usability-tray-notifications/REVIEW.md)
- **P07 READY FOR ACCEPTANCE.** O CI Windows compilou `431822fddafc4d0bebb31bba6710ec21539bfe36`. Verificamos os dois ZIPs, os 15 membros do Release, a DLL do SDK e 144 capturas sintéticas. A homologação manual continua pendente. P08 bloqueada. [Relatório](docs/evidence/p07-usability-tray-notifications/REPORT.md)

## 15/12/2026 — Aceite P07 e autorização P08
- Proprietário confirmou os 12 cenários e autorizou P08, incluindo referências visuais. [Aceite](docs/evidence/p07-usability-tray-notifications/OWNER-ACCEPTANCE.md). Candidata `431822f`, base `a649d4f`.
- P08: proposta de instalador por usuário, ZIP sem instalação (perfil Windows), configuração inicial com motores externos verificados e distribuição 1.0.0. [Referências](docs/design/p08/README.md). A main é privada, licença do aplicativo não definida; canal, licença, marca e assinatura exigem decisão/verificação. Não publicar release oficial nem mudar visibilidade sem aprovação. Preservar AGENTS.md, P06/P07 e esquema 15. Conferência do HTML pendente.

## 15/12/2026 — P08-D01

- O proprietário definiu `Magayver89/MediaFlow` como repositório único para desenvolvimento e distribuição gratuita, sem anúncios ou assinaturas. GitHub Releases será o canal oficial. O atualizador P06 conserva a origem existente. A licença do código-fonte permanece pendente.
- GitHub já apresentava o repositório como público na primeira consulta desta execução. A auditoria examina conteúdo já exposto. Preservar o histórico e reportar achados ao proprietário sem reproduzir valores sensíveis. A mudança de visibilidade cabe ao proprietário.
- GitHub Desktop sincronizado em `54ce4417b302b9e516b3abe5f128171fecf9433a`. Protótipo conferido em perfil isolado por loopback, sem captura ou operação real de instalação. A publicação oficial depende da homologação formal e de autorização específica.
- A auditoria identificou endereços pessoais em metadados Git. Preservar o histórico e manter restrita a informação detalhada desse achado. A revisão dos 39 artefatos e o OCR de 470 imagens únicas compõem o registro de exposição. [Auditoria](docs/evidence/p08-distribution-release/AUDIT.md)
- O ZIP usa o manifesto existente e esquema 15. Para o primeiro setup, o Inno Setup verificado produz uma candidata de laboratório. A aceitação da P08 depende das proteções de reinstalação e desinstalação e de ambiente Windows limpo. [Relatório P08](docs/evidence/p08-distribution-release/REPORT.md)
- A candidata `644194145ca5ada6a693ca56e2fd55950ba283e3` passou no CI Windows na segunda tentativa. O agente baixou os quatro artefatos e conferiu checksums, versão, arquitetura, DLL Release, inventários e capturas. O ZIP também abriu e encerrou localmente em perfil descartável com SQLite 15 íntegro. **P08 BLOCKED** até concluir os gates de distribuição e homologação. [Evidências P08](docs/evidence/p08-distribution-release/REPORT.md)
