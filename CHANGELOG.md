# Changelog

## P08 — Candidata de laboratório 1.0.0

- Registra GitHub Releases no próprio `Magayver89/MediaFlow` como canal oficial futuro e conserva a origem do atualizador P06. [Auditoria de exposição](docs/evidence/p08-distribution-release/AUDIT.md)
- Acrescenta configuração inicial no perfil novo, com acesso às opções de motores e ao diagnóstico existentes e seleção de destino em NTFS local.
- Prepara ZIP Windows x64 compatível com o manifesto P06 e um instalador de laboratório para instalação inicial. A homologação, a reinstalação e a desinstalação seguras continuam em aberto. [Evidências](docs/evidence/p08-distribution-release/REPORT.md)

## P06 em desenvolvimento — 14/12/2026

- Acrescenta acesso opcional por perfil Firefox autorizado ou arquivo Netscape local, teste explícito de metadados e revisão persistente da fonte de acesso para os lotes.
- Acrescenta logs técnicos sanitizados, retenção e exportação local, além de diagnóstico de fila, configuração de encoder e bloqueios do provedor.
- Introduz migração 13 e protocolo de catálogo e preparação de motores gerenciados. A ativação do aplicativo completo permanece em aberto. [Evidências](docs/evidence/p06-auth-diagnostics-updates/REPORT.md).

## P05-R1 — 14/12/2026

- Publicações incertas de mídia ou legenda suspendem novos despachos em todo o perfil. A recuperação usa a trava existente e conserva arquivos, origens, reservas e histórico quando faltam provas.
- A proteção cobre lotes distintos, consultas de formatos do início, reprocessamento, tarefas individuais e operações exclusivas de legenda. O CI publica as capturas de widgets em artefato próprio. [Revisão P05-R1](docs/evidence/p05-r1-review/REPORT.md)
- O Release Windows x64 e as seis capturas sanitizadas foram conferidos após o download. [Pacote](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642/artifacts/16761545171) · [Capturas](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642/artifacts/16758894464)

## P05 — 13 e 14/12/2026

- Lotes duráveis, concorrência separada para download e processamento, pausa, parada e ações individuais. Progresso da playlist por sucessos confirmados e total autorizado do lote.
- Legendas opcionais em SRT/VTT, publicação separada, faixa MP4 selecionável e ações independentes na biblioteca. Reprocessamento de mídia local mediante verificação de identidade e autorização.
- Recuperação sob exclusividade, confirmação ou reversão comprovada da publicação NTFS e retomada parcial condicionada a atestado do arquivo e do servidor. Migrações SQLite 10–12.
- Bloqueios do provedor preservam o lote e suspendem novas solicitações. Um 429 isolado afeta a tentativa individual. [Evidências da P05](docs/evidence/p05-subtitles-queue-recovery/REPORT.md)
- A candidata Windows x64 passou no CI e seu ZIP foi conferido com o manifesto interno. [MediaFlow-Windows-x64-P05](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037/artifacts/16713499714)

## Consolidação P04-R4

- Lotes autorizados persistentes, com retomada explícita e identificação dos itens pendentes.
- HTTP 429 é registrado no vídeo afetado e a fila segue para o próximo item autorizado.
- Exclusão não recursiva de staging vazio por handle e manutenção de diretórios com identidade registrada.
- Biblioteca ativa sincronizada com o volume atestado. A ausência confirmada libera o caminho e preserva as tentativas e atestações.
- Candidata integrada Windows x64 validada pelo CI. [MediaFlow-Windows-x64-P04-R4-Final](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784) · [Evidências](docs/evidence/p04-r4-final-corrections/REPORT.md)

## P04-R4 — 10/12/2026

- Área de trabalho com navegação compacta, playlists recolhíveis, seleção coletiva e barra fixa.
- Preferências por playlist no SQLite e modo Original com extensão reservada, preservação de bytes ou unificação por cópia de streams.
- Biblioteca com filtros de extensão e modo de saída. A migração 8 preserva os vínculos e reservas existentes. [Evidências da P04-R4](docs/evidence/p04-r4-modern-workspace-native-download/REPORT.md)
- Candidata técnica Windows x64 publicada no GitHub Actions. O ZIP e os 15 arquivos internos foram conferidos. [MediaFlow-Windows-x64-P04-R4](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821/artifacts/16479366520)

## [Unreleased]
- P04-R3 corrige seleção individual e coletiva de rascunhos e tarefas registradas e alinha a barra de ações.
- Limpar lista redefine a visualização, preserva histórico e protege itens autorizados, ativos e publicações incertas. A reconsulta reapresenta a tarefa pendente.
- Iniciar download ou tarefa autoriza o início direto. Conflitos mantêm decisões explícitas, revalidação e proteção contra sobrescrita.
- P04-R3 publicada como candidata Windows x64 com SHA-256 do ZIP e dos arquivos internos verificados. [MediaFlow-Windows-x64-P04-R3](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403/artifacts/16474494412)
- Início integra consultas acumulativas, seleção, prévia global de conflitos, autorização e acompanhamento sequencial.
- Migração 7 aditiva cria a lista de trabalho persistente e vincula cada registro de execução autorizado à sua origem.
- Downloads agrega biblioteca local, filtros e tentativas. A abertura usa a associação do Windows após verificar identidade física e conteúdo. [Área de trabalho unificada](docs/evidence/p04-r2-unified-workspace/REPORT.md)
- Candidata integrada Windows x64 validada no GitHub Actions, com ZIP e arquivos internos conferidos após o download. [MediaFlow-Windows-x64-P04-R2-Unified](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044/artifacts/16362592514)
- Seleção de encoder H.264 por teste de capacidade, remux preferencial, três perfis de desempenho e fallback auditável.
- Configurações de desempenho no SQLite, congeladas por tentativa, com encoder efetivo e medidas de progresso do FFmpeg na interface.
- Migração 6 aditiva para preferências e histórico de encoders. [Desempenho da P04-R2](docs/evidence/p04-r2-performance/REPORT.md)
- Candidata Windows x64 do complemento de desempenho publicada com manifesto SHA-256 e verificada após o download. [MediaFlow-Windows-x64-P04-R2](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760/artifacts/16360191736)
- Reprocessamento explícito de origens verificadas, com registro de proveniência e nova tentativa na migração SQLite 5.
- Verificação criptográfica da cópia independente e proteção do arquivo durante a inspeção pelo FFprobe.
- Progresso de vídeo, áudio e conversão em etapas distintas.
- Cobertura Windows com encerramento abrupto do proprietário entre intenção, backup, publicação e confirmação SQLite. [Revisão P04-R1](docs/evidence/p04-r1-review/REPORT.md)
- Artefato da P04-R1 publicado e conferido após o download. [MediaFlow-Windows-x64-P04-R1](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612/artifacts/16198560128)
- Homologação manual da P03-R1 confirmada pelo proprietário com 17/17 cenários aceitos.
- Execução explícita de uma tarefa ou seleção sequencial em Downloads, com progresso, cancelamento e resultados persistidos.
- Download de faixas pelo yt-dlp, saída MP4 H.264/AAC ou MP3 com FFmpeg, capa e metadados opcionais e inspeção estrutural pelo FFprobe.
- Publicação por handle em NTFS local, com revalidação da autorização de substituição e preservação da mídia anterior em staging.
- Migração SQLite 4 para intenção de publicação, propriedade dos caminhos e histórico de substituições. [Validação da P04](docs/evidence/p04-download-and-conversion/REPORT.md)
- Publicação do pacote `MediaFlow-Windows-x64-P04` no GitHub Actions. O ZIP e os 15 arquivos do manifesto foram conferidos após o download. [Pacote Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911/artifacts/16192157270)
- P03-R1 distingue lacunas posicionais de respostas parciais e mantém itens sem identificação indisponíveis para seleção.
- Inspeção estrutural de MP4/MP3 e identificação de artefatos por arquivo observado, com migração aditiva para atestações e revalidação de decisões.
- Perfis isolados com sentinelas e teste nativo do registro de tarefas da P03.
- Pacote `MediaFlow-Windows-x64-P03-R1` publicado como artefato do workflow após a regressão Windows. [Execução nº 12](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086)
- Consulta de metadados de vídeos e playlists do YouTube com seleção, pesquisa e opções de saída globais e individuais.
- Planejamento de nomes e pastas no Windows, verificação de duplicidade e persistência da seleção e das decisões de conflito.
- Migração SQLite 2 para metadados complementares e detalhes das tarefas planejadas.
- Publicação do pacote `MediaFlow-Windows-x64-P03` com manifesto SHA-256 no GitHub Actions. [Execução nº 10](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935)
- Homologação manual da P02-R1 confirmada pelo proprietário com 11/11 cenários aprovados.
- SQLite inicializado em segundo plano ao abrir o aplicativo, com notificação de falha. A recuperação da fila exige propriedade exclusiva na P05.
- Cobertura nativa complementar do encerramento por timeout do processo principal e de duas gerações de descendentes.
- Publicação de `MediaFlow-Windows-x64-P02-R1` com o manifesto SHA-256 do pacote após a regressão Windows x64. [Execução do workflow](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097)
- Persistência SQLite inicial com migração transacional, prevenção de tarefas ativas duplicadas e recuperação do estado da fila.
- Execução de processos Windows com Job Objects, captura de saída, timeout e cancelamento.
- Diagnóstico de SQLite, motores externos, gravação e espaço em Configurações.
- Workflow Windows x64 validado com a publicação do pacote `MediaFlow-Windows-x64-P02` e de seu manifesto SHA-256.
- Estrutura Flutter Desktop para Windows x64 com runner configurado para `MediaFlow.exe`.
- Interface Material 3 em pt-BR com o SVG aprovado, cinco seções e navegação adaptável à largura da janela.
- Configuração de tema claro, escuro ou do sistema, com preferência local.
- Geração do ícone multirresolução, testes automatizados e workflow Windows x64.
- Homologação Windows da P01-R1 com builds Debug e Release, integração nativa, identidade aprovada e 9 de 9 cenários manuais aprovados.
- Publicação do pacote Release Windows x64 e de seu manifesto SHA-256 como artefato do GitHub Actions.
- Baseline de requisitos, arquitetura, backlog, testes e identidade visual do MediaFlow.
- Versão 1.0.0 planejada; nenhuma release publicada.

## P06-R1 — 15/12/2026

- Acrescenta seleção de pacotes intactos lado a lado, diário independente e protocolo de saúde binária isolada.
- Acrescenta restauração da configuração original dos motores, exportação consolidada sanitizada e eventos permitidos da fila.
- Registra identidades para recuperar staging interrompido sem excluir objetos divergentes. [Evidências](docs/evidence/p06-r1-completion/REPORT.md)

## P06-R2 — 15/12/2026

- Vincula a autorização Firefox à identidade física da pasta protegida por DPAPI e unifica a política de miniaturas nos pontos de entrada e saída.
- Adia a seleção definitiva da atualização até prova da abertura operacional e registra a recuperação de uma abertura interrompida.
- Permite evolução SQLite comprovada em cópia consistente e confirma pacote e banco na mesma transação. O rollback incompatível preserva as novas gravações do banco ativo.
- Acrescenta laboratórios Windows para interrupções e backup SQLite com WAL e migração sintética. [Evidências](docs/evidence/p06-r2-final-gates/REPORT.md)

## P06-R3 — 15/12/2026

- Vincula a restauração manual ao ciclo da instalação gerenciada e verifica os dois membros FFmpeg/FFprobe antes das sondagens de restauração.
- Consulta as versões dos motores sob a mesma guarda de fila e publicação incerta da consulta de atualização.
- Isola o registro dos membros extraídos dos callbacks de progresso da interface, preservando a validação do manifesto após a transferência.
- Apresenta no painel os estados já persistidos pelo atualizador. Acrescenta ensaios de interrupção de motores em NTFS e capturas da matriz de widgets sintéticos. [Evidências](docs/evidence/p06-r3-acceptance/REPORT.md)

## P07 — 15/12/2026

- Revisão de vários links com seleção, escopo explícito e consultas sequenciais.
- Monitor de links copiados, bandeja e notificações opcionais no Windows.
- Atalhos locais e soma da duração conhecida da seleção.
- Migração 15 com três preferências desktop. O laboratório de atualização utiliza evolução sintética para a v16.
