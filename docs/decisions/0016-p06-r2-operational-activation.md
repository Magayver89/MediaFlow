# ADR 0016 — Confirmação operacional e fontes atestadas

## Atualização do aplicativo

O diário independente distingue a saúde preliminar, a abertura provisória, a confirmação durável e a abertura que falhou. O teste preliminar executa o conjunto completo em modo isolado. Na abertura provisória, a seleção ativa continua apontando para o conjunto anterior. A candidata confere a identidade do executável, o esquema do perfil, os serviços essenciais e a renderização inicial. A prova vincula versão, esquema e um desafio novo. A seleção muda em transação somente após a prova dessa tentativa.

Os bytes 0 e 1 de `execution.lock` permanecem exclusivos durante a transição. O lançador libera o byte 2 para a janela indicada e confirma que a trava compartilhada da candidata continua ocupada antes de gravar a seleção. A candidata aguarda confirmação no diário e a liberação da trava de execução antes de disponibilizar a área de trabalho. A recuperação revoga comprovantes da abertura interrompida e conserva os pacotes atestados. A atualização segue lado a lado.

## Evolução do SQLite

O laboratório de evolução usa o backup online do SQLite para incluir transações confirmadas no WAL. Migra uma cópia com identidade distinta dentro de uma transação. Os cenários verificam integridade, chaves estrangeiras, interrupção antes do commit e compatibilidade da versão anterior com os dados escritos após a atualização. A recusa de um rollback incompatível preserva o banco atual.

O manifesto pode declarar explicitamente `compatibleSourceSchemas` para uma evolução de esquema. O coordenador interrompe os despachos, faz backup consistente do banco ativo e grava uma intenção vinculada à cópia. A candidata usa as suas próprias migrações sobre essa cópia, valida a identidade e emite a prova vinculada à tentativa. A confirmação seleciona o pacote e o banco na mesma transação do diário. O perfil original permanece preservado. Um lançador anterior pode delegar ao pacote selecionado sem tentar reabrir o novo esquema para gravação.

O rollback verifica a compatibilidade com o banco atualmente selecionado. Se o esquema divergir, a operação conserva o conjunto e os dados atuais, incluindo gravações posteriores à ativação. A restauração automática de uma cópia anterior permanece bloqueada. A migração v15 existe apenas no checkout sintético do laboratório. As migrações de produção 1 a 14 são preservadas.

## Firefox e miniaturas

A autorização Firefox guarda caminho e identidade NTFS da pasta na referência DPAPI. O serviço reabre e verifica a mesma pasta antes do uso e mantém os handles dos ancestrais e da pasta durante o processo autorizado. As alterações internas normais do Firefox continuam permitidas. Uma referência legada ou árvore substituída exige autorização explícita e nova revisão.

A política de miniaturas restringe esquema, origem e caminho na consulta, na persistência e ao exibir ou incorporar uma capa. O cliente dedicado usa HTTPS com limite de tempo e tamanho e rejeita redirecionamentos. As requisições de miniatura não carregam credenciais de acesso. O placeholder mantém a geometria dos cartões.

## Validação posterior na P06-R3

A apresentação lê as fases do diário já gravadas pelo coordenador. O modo de recuperação usa os temas e a localização do aplicativo. Os callbacks de registro enviados ao isolate de extração carregam apenas o diário SQLite e os nomes dos objetos em staging. O callback de progresso permanece no isolate que iniciou a atualização. A guarda de despacho envolve a consulta de versões e a sondagem de motores. A prova da configuração manual pertence a cada instalação gerenciada e é consumida junto com a gravação do evento de restauração.

[ADR anterior](0015-p06-r1-application-activation.md) · [Evidências da revisão](../evidence/p06-r3-acceptance/REPORT.md)
