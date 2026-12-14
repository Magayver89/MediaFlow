# ADR 0013 — Fila concorrente, legendas e recuperação

**Data** 13/12/2026

O SQLite registra as tarefas novas e a autorização em uma transação `BEGIN IMMEDIATE`. A migração 10 mantém a ordem e a ocorrência de cada membro, os limites configurados e aplicados, os comandos de interrupção e os eventos. O `execution.lock` do perfil concede uma única coordenação entre instâncias. Cada trabalhador reivindica o item em transação e usa uma tentativa com staging próprio. As preferências de desempenho são capturadas para novos lotes.

O escalonador transfere e processa com limites independentes. A transferência libera sua vaga antes da espera por processamento. O staging limita as tentativas residentes a duas vezes as transferências mais as vagas de processamento. Uma reserva agregada por volume antecede a vaga de processamento. O limite de CPU explícita considera metade da quantidade de processadores lógicos. Encoders de hardware ou Automático mantêm uma vaga de processamento até haver evidência de sessões adicionais.

Pausar bloqueia o despacho e encerra transferências em ponto recuperável. Processamento ativo pode terminar. Parar também cancela processamento até a fronteira de publicação crítica. Comandos individuais são serializados por ID e a marca de interrupção antecede a interrupção do processo. Cancelamentos duráveis ganham precedência na recuperação. Estruturas de autorização permitem calcular sucessos sobre o total congelado e identificar o lote em cada grupo.

HTTP 429 individual é tratado como falha por vídeo. Dois IDs limitados numa janela de 30 segundos suspendem o lote por pelo menos um minuto. O prazo do provedor prevalece quando conhecido. O prazo mais restritivo é persistido e conferido antes de cada nova solicitação. Somente HTTP 408 e 500 sem espera do provedor recebem até três novas tentativas automáticas, em 1, 2 e 4 segundos.

A migração 11 separa tentativas e artefatos de legendas e guarda versões anteriores de MP4. Uma faixa selecionável usa `mov_text` com cópia das faixas existentes. O arquivo lateral e a faixa incorporada têm confirmações independentes. A mídia concluída conserva seu resultado mesmo se uma legenda ficar pendente. A publicação incerta suspende novos despachos e preserva a intenção. Validação considera formato, Unicode, duração, idioma e identidade do artefato.

A migração 12 registra provas de parciais. O handle que escreve atesta identidade, tamanho e SHA-256 antes de fechar. O coordenador só aceita a continuação com o mesmo formato, URI validada, ETag forte, tamanho exato e resposta `206` coerente. O destino e o staging são validados, e a URL assinada fica apenas na memória. Se a prova faltar ou a representação mudar, o parcial original fica preservado. Origens completas e verificadas têm preferência para reprocessamento local.

Na inicialização, a recuperação adquire a trava e verifica intenção, identidade, SHA-256, validação estrutural e confirmação SQLite. Pode comprovar uma publicação já efetuada ou restaurar um predecessor atestado quando o caminho continua livre. A sincronização inicial da biblioteca aguarda a recuperação para evitar disputa pela mesma trava. Casos ambíguos conservam arquivos e estado pendente. O próximo despacho depende de uma ação explícita do usuário.

### Revisão P05-R1

O escopo do bloqueio é o perfil protegido pela trava de execução. O SQLite busca intenções de mídia ainda sem confirmação e intenções pendentes ou interrompidas de legenda, inclusive quando o registro de mídia antecede a autorização de lotes. A recuperação pode confirmar um registro legado a partir das mesmas provas NTFS e FFprobe. O histórico de eventos da fila só recebe evento de lote quando essa associação já existe.

A verificação antecede o despacho, a consulta de formatos vinculada ao início e as operações independentes de legenda. A ligação entre trava, reconciliação e verificação evita uma janela de nova execução entre essas etapas. Guardas por caminho continuam a proteger a transação e a publicação. O escalonador mantém o bloqueio imediato quando a incerteza surge durante a execução. [Reprodução e testes](../evidence/p05-r1-review/REPORT.md)
