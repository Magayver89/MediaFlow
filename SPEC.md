# MediaFlow — Especificação funcional v1.0.0
Status: escopo aprovado; detalhes técnicos sujeitos à validação. Data: 06/12/2026 (Brasil).

## R01 — Plataforma e UX
Windows x64, Flutter Desktop/Dart, pt-BR, Material 3, tema claro/escuro/sistema. A navegação principal tem três seções. Início reúne consultas, seleção e execução. Downloads reúne biblioteca local e histórico básico. Configurações mantém aparência, caminhos e diagnóstico. Identidade aprovada em docs/identity/IDENTITY.md. Aplicativo gratuito sem anúncios/assinatura; distribuição portátil e instalador. Sem servidor obrigatório.

## R02 — Entrada e consulta
Colar um ou vários links YouTube, detectar links copiados mediante configuração de monitoramento da área de transferência, sem enviar conteúdo não relacionado. Consultar título, canal, miniatura, duração e formatos quando disponíveis. Distinguir vídeo individual, playlist e link com vídeo + playlist (oferecer escolha). Nenhum download antes de autorização explícita. Mostrar metadados ausentes explicitamente.

## R03 — Lista de trabalho, vídeos e playlists

A área Início acumula vídeos individuais e itens de várias playlists, com identificadores próprios. Cada item conserva origem, posição, seleção e preferências. A pasta de cada playlist e o destino individual podem ser editados. Repetir uma consulta atualiza os metadados sem duplicar a mesma origem e posição. Outra saída pode ser criada para o mesmo vídeo quando o perfil ou destino é distinto. A lista é restaurada pelo SQLite e continua disponível para novas consultas durante a execução.

O clique em **Iniciar download (N)** constitui autorização explícita para o conjunto selecionado. **Iniciar tarefa** autoriza o item correspondente. Sem conflitos que exijam uma escolha, o aplicativo verifica e inicia os itens elegíveis diretamente. Conflitos de pasta e arquivo são avaliados no conjunto selecionado. A substituição de arquivo exige decisão específica vinculada à identidade observada. Publicações incertas ficam pendentes de reconciliação.

Itens concluídos permanecem visíveis e desmarcados até a limpeza. **Limpar lista** redefine link, filtro, seleção e prévia. A limpeza oculta tarefas que ainda aguardam autorização e preserva arquivos, registros, histórico, reservas, tentativas e atestações. Itens em execução, integrantes do lote autorizado e publicações incertas ficam visíveis. A reconsulta pode reapresentar a tarefa pendente existente para nova autorização.

Consultar itens antes do download; exibir título, posição original, duração/miniatura quando disponível e estado. Seleção individual, marcar/desmarcar todos, inverter, pesquisar e selecionar somente novos. Os comandos coletivos abrangem rascunhos e tarefas registradas elegíveis, inclusive fora do filtro. **Selecionar somente novos** exclui registros duplicados, downloads já válidos e itens indisponíveis. Permitir qualidade e legendas por item além da configuração global. Criar pasta com título original da playlist ao iniciar os selecionados; nome editável quando necessário. Preservar posição internamente, nunca no nome. Itens privados/excluídos/indisponíveis não impedem os demais, salvo bloqueio global de acesso.

## R04 — Vídeo
MP4 final. Original = maior resolução disponível; alta até 1080p, média até 720p, baixa até 480p; não ampliar artificialmente. Preferir H.264/AAC para compatibilidade, remux sem perda quando compatível; recodificar quando necessário. Original significa resolução máxima, não necessariamente bytes/codec originais. Exibir resolução real e avisar sobre fallback. Baixar primeiro, depois unificar/converter localmente; validar com FFprobe antes de concluir.

Para recodificação H.264, usar seleção automática por capacidade validada como padrão. Oferecer NVIDIA NVENC, Intel Quick Sync, AMD AMF ou CPU, seleção de adaptador quando o motor a permite, e os perfis Rápido, Equilibrado e Qualidade máxima. O padrão é Equilibrado com preferência por remux e fallback para CPU. Revalidar a disponibilidade com mídia sintética e mostrar o encoder efetivo e as medidas disponíveis do FFmpeg. Congelar a configuração de cada tentativa. Uma falha de hardware pode levar a outra codificação a partir das mesmas origens verificadas. Cancelamento e falhas de disco, permissão ou integridade interrompem a tentativa.

## R05 — Áudio
Baixar apenas faixa de áudio quando disponível; MP3 final em 320/192/128 kbps ou taxa personalizada válida. Não prometer melhora de qualidade pela conversão. Adicionar título, artista quando identificável, capa quando disponível; metadados MP4 disponíveis preservados quando viável. Falhas em metadados opcionais devem ser reportadas sem corromper mídia.

A conversão MP3 usa a CPU.

## R06 — Legendas opcionais
Desativadas por padrão. Consultar idiomas e disponibilidade; português preferencial, inglês/espanhol e outros idiomas disponíveis. Preferir oficiais; permitir automáticas como alternativa. SRT padrão, VTT opcional. Arquivo separado, incorporado ao MP4 como faixa selecionável ou ambos; jamais gravar na imagem por padrão. Permitir baixar somente legendas, inclusive depois de concluir mídia ou no modo MP3 (separadas). Para MP4, converter faixa de legenda a codec compatível quando necessário. Ausência/falha de legenda não bloqueia mídia; mostrar aviso e permitir tentar novamente somente a legenda. Registrar por vídeo, idioma, origem, formato, destino e modo.

## R07 — Arquivos e pastas
Vídeo individual diretamente no destino; playlist em subpasta com título original. Nome final = título original + .mp4 ou .mp3. Sem número, ID, nome de canal ou qualidade adicionados. Preservar Unicode e espaços; tratar somente incompatibilidades Windows (caracteres inválidos, nomes reservados, pontos/espaços finais e limites de caminho). Legenda separada: título + código de idioma + extensão. Nunca usar metadados como caminho sem sanitização e contenção no diretório escolhido. Para colisões de nomes, oferecer substituir, ignorar ou renomear explicitamente; não sobrescrever por padrão. Não gerar sufixos automáticos de mídia sem autorização. Destino de playlist com mesmo título mas ID diferente: detectar e pedir decisão. Gravar em staging, validar e publicar sem sobrescrita silenciosa. Remover temporários apenas após êxito; preservar mídia original em caso de falha, e permitir manter original.

## R08 — SQLite e duplicidade
Guardar youtube_id (não no nome do arquivo), playlist_id, título, posição, formato, qualidade solicitada, resolução/bitrate efetivos, caminho, tamanho, status, datas e dados de legenda. Identificar downloads por ID + perfil de saída + destino normalizado; perfil inclui qualidade/bitrate e outros parâmetros relevantes. Conferir existência e validade do arquivo final antes de ignorar. MP3/MP4 e qualidades distintas são permitidos, sujeitos a conflito de nome. Se arquivo excluído ou falha anterior, permitir novo download. Título alterado não muda identidade. Outra playlist: oferecer cópia de arquivo válido existente, sem novo download; verificar conflito/destino. Impedir duplicidade ativa concorrente e manter histórico persistente.

## R09 — Fila e execução
Fila persistente com progresso individual e geral, velocidade, ETA quando conhecido, fases de consulta, download, unificação, conversão, validação, sucesso, erro, cancelamento, indisponível e pausa. Downloads simultâneos configuráveis 1–5 (padrão 1); conversões simultâneas configuráveis (padrão 1). Pausar fila, cancelar item ou lote, repetir item com erro, retomar quando suportado. Se aplicativo encerrar, persistir fila e reconciliar tarefas interrompidas no próximo início. Erro isolado não impede demais; bloqueios globais pausam fila. Notificar término e permitir minimizar na bandeja. Abrir arquivo/pasta, histórico, pesquisar e filtrar.

**Biblioteca Downloads na P04-R2.** Pesquisa, filtro de formato, detalhes de YouTube e tentativas usam exclusivamente registros locais. Para apresentar um arquivo como disponível, o aplicativo confere presença, identidade física, tamanho e SHA-256. Arquivos ausentes, alterados, substituídos ou com identidade desconhecida recebem estados distintos. A abertura de arquivo ou pasta é entregue ao Windows após nova verificação.

## R10 — Autenticação e acesso
Padrão sem autenticação. Modos mutuamente exclusivos: sem autenticação, navegador/perfil explicitamente autorizado, arquivo cookies.txt fornecido pelo usuário. Não pedir senha Google; não misturar parâmetros nem armazenar conteúdo de cookies no SQLite/logs. Configurar/testar acesso de forma explícita; mostrar limitações dos navegadores. Erros de sessão expirada ou verificação de robô pausam a fila sem nova tentativa automática. Orientar acesso oficial e só retomar por ação do usuário se permitido. Respeitar CAPTCHA, restrições, proteções do navegador e limites do serviço. HTTP 429 em um vídeo encerra a tentativa daquele vídeo e a fila segue com o próximo autorizado. Informar riscos de uso de conta. Uso somente para conteúdo autorizado.

## R11 — Diagnóstico, manutenção e segurança
Diagnosticar versões e presença de yt-dlp, FFmpeg, FFprobe, Deno, acesso, disco e permissão de destino. Classificar erros e preservar evidência sanitizada. Defaults conservadores: 2 fragmentos, sem limitação de velocidade forçada e sem throttled-rate; até 3 novas tentativas de falhas transitórias, com espera limitada. Sem retry automático para autenticação. Atualização independente de componentes e aplicativo via fontes oficiais, integridade verificável, teste e rollback; sem atualizar durante tarefa ativa. Logs em português com detalhe técnico sanitizado, exportar/copiar/limpar. Não expor cookies, tokens ou URLs sensíveis. Não versionar dados privados, binários ou mídia.

## R12 — Distribuição e aceite
Instalador e portátil Windows x64, dependências resolvidas de forma explícita. Revisar licenças dos componentes e disponibilidade comercial do nome antes de distribuir. Testar build Windows, instalador, conversões, recuperação, legendas, UX e acesso com conteúdo autorizado. Nenhuma promessa de funcionamento irrestrito no YouTube.

## R13 — Área de trabalho e modo Original na P04-R4

A área de trabalho agrupa ocorrências por ID de playlist e mantém vídeos individuais em um grupo separado. Pesquisa, expansão e seleção são independentes. Um grupo recolhido participa da seleção e exibe o progresso de suas tarefas. A barra fixa apresenta a contagem e as ações de execução e limpeza. A saída segue a precedência item, playlist e global, e a autorização congela o plano da tarefa.

MP4 permanece como padrão. O modo Original preserva os codecs da mídia disponibilizada pelo YouTube e é independente da resolução escolhida. Arquivo único conserva os bytes. Faixas separadas usam cópia de streams em MP4, WebM ou Matroska. O plano fixa a extensão antes da reserva. Mudanças da origem exigem revalidação. Os nomes seguem o título original com a extensão efetiva, sujeitos às regras de sanitização e conflito de R07. A biblioteca mostra formato efetivo, modo solicitado, codecs e proveniência. Legendas em Original são registradas como arquivos separados para a P05. [Contrato visual](docs/design/p04-r4/README.md)
## R14 — Consolidação da P04-R4

A execução da P04 é sequencial e autoriza todos os planos elegíveis da seleção. O SQLite mantém o lote, sua ordem, as opções congeladas e os pendentes após cancelamento, bloqueio ou fechamento. **Continuar fila** exige ação explícita. Uma tentativa com publicação incerta exige reconciliação antes de retomar o lote. Uma falha individual, inclusive HTTP 429 em um vídeo, permite processar os itens seguintes. Verificação humana, autenticação, falha geral de rede, falta de motor, indisponibilidade da unidade, falta de espaço e falha grave de persistência interrompem novas solicitações.

O staging de uma publicação concluída pode ser removido por handle quando sua identidade estiver comprovada e o Windows confirmar que está vazio. A manutenção conserva diretórios sem prova. A sincronização da biblioteca inativa somente registros com ausência confirmada no volume atestado e com propriedade do caminho revalidada. Tentativas e atestações permanecem no histórico.

Na P05, os downloads simultâneos serão configuráveis de 1 a 5, com padrão de 1. Conversões terão configuração independente, inicialmente 1. A quantidade de vagas não limita o tamanho da fila. Cada vaga liberada inicia o próximo item autorizado elegível, independentemente da conclusão dos demais itens.

## R15 — Evolução de interface P05

Preservar a composição P04-R4 aprovada. A ação principal alterna Iniciar download (N), Pausar e Continuar fila, com estados de transição quando necessário; Parar é ação independente. A pausa bloqueia novos despachos e preserva pendências; transferências retomáveis somente quando verificadas, e processamento/publicação aguardam ponto seguro. O progresso da playlist é a quantidade de IDs autorizados concluídos com sucesso dividida pelo total autorizado congelado daquele lote/grupo. Exibir número percentual e barra no cabeçalho inclusive recolhido; falhas não contam como sucesso. Preservar progresso individual. [Contrato visual P05](docs/design/p05/README.md).

## R16 — Autorização, concorrência e recuperação na P05

O lote registra os itens elegíveis, sua ordem, a ocorrência de cada playlist, as opções e os limites no momento da autorização. As vagas de download e processamento são independentes entre 1 e 5, inicialmente uma por etapa. O próximo membro elegível é despachado quando há vaga e capacidade de staging. Mudanças de preferência valem para novos lotes. Limpeza, pesquisa e seleção posteriores mantêm a autorização e o denominador.

Pausa, parada e controles individuais conservam pendências, origens comprovadas e o histórico. A recuperação local requer propriedade exclusiva. O usuário aciona a continuação explicitamente. Intenções incertas exigem prova da identidade física, conteúdo e propriedade antes da confirmação ou restauração. Um HTTP 429 individual encerra a tentativa daquele item. Indícios de limitação generalizada ou prazo informado pelo provedor suspendem novos pedidos. Retentativas automáticas são limitadas a falhas comprovadamente transitórias.

O bloqueio de publicação incerta abrange o perfil inteiro, incluindo mídia e legendas de outros lotes e tentativas antigas sem lote. Início, retomada, execução individual, reprocessamento e operações exclusivas de legenda exigem reconciliação segura antes de prosseguir. A consulta de formatos necessária ao início segue a mesma verificação. A recuperação automática restaura somente estados comprováveis. O despacho continua a exigir ação explícita.

## R17 — Legendas opcionais na P05

A configuração fica desativada por padrão e é congelada por item, playlist ou global. Priorizar legendas oficiais e permitir automáticas mediante preferência explícita. Mostrar disponibilidade real e respeitar o idioma escolhido. Publicar SRT ou VTT separado em MP4, MP3 e Original, com faixa selecionável também disponível em MP4. Incorporar a faixa por cópia de áudio e vídeo, inclusive ao usar um MP4 local atestado mediante autorização específica. A legenda tem identidade, histórico, validação, reserva e publicação próprios. Falhas opcionais mantêm a mídia confirmada e permitem repetir somente a legenda.

## R16 — Evolução P06

A P05-R1 foi homologada em 14/12/2026. P06 autorizada. Aplicar R10 e R11 preservando os controles e proteções anteriores, inclusive o bloqueio de publicação incerta no perfil inteiro. Os controles novos pertencem a Configurações, mantendo a navegação e as telas homologadas. [Referência visual proposta](docs/design/p06/README.md). A ausência de manifesto ou fonte oficial verificável impede instalar atualizações; não inventar versões disponíveis. Não iniciar P07 antes de aceite formal.

A fonte de acesso é optativa e vinculada à autorização. A mudança de fonte exige revalidação explícita antes da retomada com a nova configuração. Logs técnicos têm retenção e projeção sanitizada próprias. A atualização dos motores requer exclusividade, origem oficial, digest, arquitetura, saúde local e seleção transacional do conjunto FFmpeg/FFprobe. A eventual atualização do aplicativo exige compatibilidade comprovada com a migração SQLite ativa. [ADR 0014](docs/decisions/0014-p06-access-logging-managed-updates.md).

## R18 — Atualização e recuperação na P06-R1

A seleção do aplicativo deve preservar o conjunto completo e registrar a intenção antes da troca. A confirmação exige saúde em processo isolado, prova de compatibilidade SQLite e exclusividade do perfil. A restauração dos motores distingue a versão gerenciada anterior e a configuração original atestada. A exportação consolidada usa apenas campos diagnósticos permitidos. [ADR 0015](docs/decisions/0015-p06-r1-application-activation.md)

## R19 — Segurança e confirmação operacional na P06-R2

A referência Firefox vincula a autorização à identidade física da pasta e à revisão de acesso. Uma referência ausente, não comprovada ou substituída exige nova autorização. Miniaturas consultadas, persistidas ou reutilizadas passam pela mesma política de origem HTTPS. O cliente de miniaturas recusa redirecionamentos e usa requisições sem credenciais.

A saúde preliminar é seguida por abertura provisória. A seleção durável aguarda prova operacional da candidata vinculada à versão e à tentativa. A recuperação preserva os dois conjuntos e bloqueia despacho enquanto a tentativa requer resolução. A evolução do SQLite requer origem compatível declarada, cópia consistente com WAL e seleção atômica da versão e do banco. O rollback exige compatibilidade com o banco ativo e preserva novas gravações. [ADR 0016](docs/decisions/0016-p06-r2-operational-activation.md)

## R20 — Validação final P06-R3

A homologação técnica exige regressão Windows isolada, matriz de falhas por grupo de motores, interrupções A–J, evolução SQLite, matriz visual em três resoluções e três temas e artefatos verificados. Os estados apresentados ao usuário derivam da seleção persistida e de resultados das operações. A prova para restaurar uma origem manual pertence ao ciclo gerenciado que a registrou. As capturas de validação usam exclusivamente widgets com dados sintéticos. A P07 exige aprovação formal do proprietário.

## R17 — Evolução P07

P06-R3 homologada em 15/12/2026; P07 autorizada. Aplicar R02 e R09 com múltiplos links, monitoramento de clipboard opt-in, bandeja e notificações. Os controles propostos estão em [docs/design/p07](docs/design/p07/README.md). Não consultar ou baixar automaticamente por detecção de link. Não iniciar com Windows nem retomar fila automaticamente. Preservar as telas e a confirmação operacional P06, inclusive durante ativação provisória; não registrar observadores de clipboard, tray ou notificações antes de abertura normal autorizada. Duração selecionada é a soma das durações conhecidas, não ETA. P08 exige aceite formal P07.

A revisão recebe um link por linha, elimina destinos equivalentes pelo escopo confirmado e mantém as consultas bem-sucedidas caso um item falhe. A bandeja conserva a janela e usa a fila existente. A saída aguarda a parada segura. As notificações começam desativadas e usam somente eventos persistidos e contagens agregadas. Os atalhos locais Ctrl+L e Ctrl+F focam os campos de entrada e pesquisa. Enter consulta a entrada de link, e Esc fecha o diálogo ativo.

## R18 — Distribuição P08

P07 homologada em 15/12/2026; P08 autorizada. Aplicar R12 e preservar o comportamento P07/P06-R3, esquema de produção 15. [Proposta visual P08](docs/design/p08/README.md). Preparar instalador Windows x64 e ZIP sem instalador, com primeira configuração explícita e o mesmo perfil Windows. Preservar perfil e mídias na desinstalação padrão. Confirmar a compatibilidade com o atualizador, inclusive o manifesto e o primeiro rollback.

**P08-D01.** O repositório `Magayver89/MediaFlow` concentra desenvolvimento e distribuição. GitHub Releases é o canal oficial, com a mesma origem que o atualizador P06 já utiliza. O aplicativo permanece gratuito, sem anúncios ou assinaturas. A distribuição 1.0.0 inclui instalador, ZIP, notas de versão, manifestos de integridade e avisos de terceiros. O proprietário controla a visibilidade e a decisão sobre a licença do código-fonte. A publicação oficial exige homologação da P08 e autorização específica.
