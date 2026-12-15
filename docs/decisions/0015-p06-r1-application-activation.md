# ADR 0015 — Ativação lado a lado do MediaFlow

O ponto de entrada Windows consulta um diário SQLite independente antes de abrir o banco do perfil. A instalação atual permanece no próprio diretório. O candidato ocupa um diretório versionado sob o perfil. A troca é uma mudança transacional de seleção no diário.

O release elegível tem origem no repositório fixado do MediaFlow, tag estável e digest do ZIP associado ao asset pela API do GitHub. O manifesto `mediaflow-update.json` vincula projeto, versão, Windows x64, esquema e inventário completo. A verificação protege os caminhos e arquivos do conjunto antes de lançar o executável. Os artefatos do GitHub Actions continuam restritos ao canal de validação.

Os bytes 0, 1 e 2 de `execution.lock` guardam fila, motores e janelas compatíveis com o protocolo. A preparação grava uma intenção durável. Na próxima abertura, o ponto de entrada só inicia a confirmação depois de adquirir exclusividade para os três bytes. A versão anterior permanece selecionada até a confirmação de saúde.

A candidata executa um modo de saúde que carrega Flutter e o asset da marca, abre SQLite em diretório temporário e inicializa serviços locais básicos. A limpeza atesta o banco criado e remove o diretório somente quando vazio e com a identidade registrada. A resposta vincula um desafio aleatório à versão e ao esquema. O processo tem prazo limitado. A seleção anterior é preservada em caso de falha ou interrupção anterior à confirmação.

O atualizador admite o mesmo esquema observado no banco existente. O preflight usa SQLite somente leitura e verifica aplicação, integridade, histórico e chaves estrangeiras. A saúde usa um banco separado. Uma mudança de esquema fica bloqueada antes da ativação. A restauração de um pacote anterior repete a saúde e a verificação de compatibilidade do banco atual. Esse protocolo não precisa de backup de dados para permitir a troca binária de mesmo esquema.

A migração 14 registra a configuração original dos motores e as identidades de arquivos de staging. A restauração mantém as atestações abertas até a mudança transacional. A recuperação remove arquivos comprovados e preserva objetos desconhecidos. Os logs técnicos recebem eventos permitidos da fila. O diagnóstico exportável omite caminhos, títulos e dados de autenticação.

[Protocolo anterior](0014-p06-access-logging-managed-updates.md) · [SQLite Backup API](https://sqlite.org/backup.html) · [SQLite WAL](https://sqlite.org/wal.html)
