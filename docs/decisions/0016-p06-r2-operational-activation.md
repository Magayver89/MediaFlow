# ADR 0016 — Confirmação operacional e fontes atestadas

## Atualização do aplicativo

O diário independente distingue a saúde preliminar, a abertura provisória, a confirmação durável e a abertura que falhou. O teste preliminar executa o conjunto completo em modo isolado. Na abertura provisória, a seleção ativa continua apontando para o conjunto anterior. A candidata confere a identidade do executável, o esquema do perfil, os serviços essenciais e a renderização inicial. A prova vincula versão, esquema e um desafio novo. A seleção muda em transação somente após a prova dessa tentativa.

Os bytes 0 e 1 de `execution.lock` permanecem exclusivos durante a transição. O lançador libera o byte 2 para a janela indicada e confirma que a trava compartilhada da candidata continua ocupada antes de gravar a seleção. A candidata aguarda confirmação no diário e a liberação da trava de execução antes de disponibilizar a área de trabalho. A recuperação revoga comprovantes da abertura interrompida e conserva os pacotes atestados. A atualização segue lado a lado.

## Evolução do SQLite

O laboratório de evolução usa o backup online do SQLite para incluir transações confirmadas no WAL. Migra uma cópia com identidade distinta dentro de uma transação. Os cenários verificam integridade, chaves estrangeiras, interrupção antes do commit e compatibilidade da versão anterior com os dados escritos após a atualização. A recusa de um rollback incompatível preserva o banco atual.

A troca de esquema em produção permanece condicionada à vinculação durável entre o pacote e o banco escolhido e à prova de compatibilidade para rollback. A estratégia de laboratório com esquema sintético serve como evidência técnica. A regra de produção continua exigindo o mesmo esquema efetivo. As migrações 1 a 14 são preservadas.

## Firefox e miniaturas

A autorização Firefox guarda caminho e identidade NTFS da pasta na referência DPAPI. O serviço reabre e verifica a mesma pasta antes do uso e mantém os handles dos ancestrais e da pasta durante o processo autorizado. As alterações internas normais do Firefox continuam permitidas. Uma referência legada ou árvore substituída exige autorização explícita e nova revisão.

A política de miniaturas restringe esquema, origem e caminho na consulta, na persistência e ao exibir ou incorporar uma capa. O cliente dedicado usa HTTPS com limite de tempo e tamanho e rejeita redirecionamentos. As requisições de miniatura não carregam credenciais de acesso. O placeholder mantém a geometria dos cartões.

[ADR anterior](0015-p06-r1-application-activation.md)
