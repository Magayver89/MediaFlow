# 0002 — SQLite e diretórios de dados

O MediaFlow usa `sqlite3` 3.5.2, com driver FFI de licença MIT e biblioteca SQLite empacotada pelos hooks de código nativo do Dart. Avaliamos Drift 2.35.4. Drift oferece consultas tipadas, atualizações reativas e facilidades de migração sobre o mesmo motor, enquanto os repositórios desta fase precisam de SQL curto, transações explícitas e poucos pontos de entrada. O acesso direto evita uma camada adicional de geração e manutenção. Esta decisão considera a simplicidade do esquema atual. A execução das operações de configuração em isolate mantém os custos de I/O e da espera em SQLite fora da interface. [sqlite3 3.5.2](https://pub.dev/packages/sqlite3/versions/3.5.2) · [Drift Native](https://pub.dev/documentation/drift/latest/native/)

O pin respeita o Flutter 3.44.0. A resolução de `sqlite3` 3.9.3 falhou porque `hooks` e `record_use` exigiam `meta` 1.19, enquanto o SDK fixa 1.18.0. A resolução completa fica no lockfile. O runner inclui `sqlite3.dll`; os testes verificam a biblioteca usada em execução.

## Esquema, migração e recuperação

- Cada conexão verifica o arquivo, habilita chaves estrangeiras e configura `busy_timeout = 3000` ms. WAL permite leitura durante gravação, mantendo um escritor por vez. A inicialização aplica a migração e atualiza `application_id`, `user_version` e o histórico sob `BEGIN IMMEDIATE`.
- A primeira migração usa tabelas STRICT, chaves estrangeiras, restrições e índices. IDs do YouTube são texto. A fila conserva a posição capturada na criação mesmo quando o catálogo de itens é atualizado.
- Um índice único parcial protege a identidade ativa formada por ID, perfil de saída e destino absoluto normalizado. O perfil codifica formato e qualidade ou bitrate. A comparação do destino normaliza separadores, segmentos e caixa segundo a configuração Windows usual. A identificação de aliases físicos de destino fica para a resolução de caminhos antes da publicação de mídia.
- A reconciliação marca tentativas abertas e tarefas em execução como interrompidas na mesma transação. O bootstrap da P02 é o único consumidor da fila. O futuro agendador deve assumir propriedade exclusiva antes de reconciliar tarefas. A P02 persiste a transição e o registro de artefato juntos; validação de mídia e reconciliação de arquivos no disco pertencem ao fluxo das fases seguintes.
- Falhas de integridade, versões desconhecidas e indisponibilidade recebem diagnósticos. O arquivo original é preservado para recuperação.

## Dados por usuário

O banco fica em `%LOCALAPPDATA%\MediaFlow\data\mediaflow.db` e é criado no primeiro acesso à infraestrutura. O arquivo `appearance.txt` da P01 continua sendo a fonte da preferência de tema. A tabela `settings` restringe as chaves persistidas a caminhos de motores, da pasta confiável e do destino. O futuro modo portátil precisará de uma ativação explícita e de um diretório de dados gravável, com migração deliberada das configurações e tratamento dos arquivos WAL associados. O diretório do executável é usado para localizar componentes empacotados do próprio MediaFlow.
