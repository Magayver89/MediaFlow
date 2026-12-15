# Arquitetura técnica
O [plano de implementação](../../PLAN.md) descreve o pipeline local, da interface Flutter à fila Dart, com SQLite, adaptadores de processos, staging, validação e publicação.

## Estrutura da P01

- `lib/main.dart` inicia o aplicativo dentro do `ProviderScope`.
- `lib/core` reúne o aplicativo Material 3, os temas e o shell responsivo da navegação.
- `lib/domain/settings` contém a preferência de aparência e a interface de persistência em Dart puro. `lib/data` implementa a gravação em disco.
- `lib/features` contém Início, Downloads e Configurações. O controle da aparência usa Riverpod e injeta o repositório.
- `lib/widgets` concentra o símbolo SVG e o painel compartilhado pelas seções em preparação.
- `lib/services` é o ponto de entrada planejado para os adaptadores externos da P02.
- `windows`, `scripts`, `test`, `integration_test` e `.github/workflows` contêm o runner, o gerador de ícone e a validação.

Consulte as [decisões técnicas da P01](../decisions/0001-bootstrap-flutter-windows.md).

## Infraestrutura da P02

- `lib/domain/persistence` expõe registros e contratos de catálogo e fila. `lib/data/sqlite` aplica o esquema e as migrações, implementa os repositórios e reconcilia estados interrompidos.
- `lib/services/process` executa caminhos absolutos por meio do auxiliar `windows/process_host`, com pipes independentes e Job Objects.
- `lib/services/engines` valida a origem configurada, o cabeçalho executável e a versão dos motores. `lib/services/infrastructure` reúne o diagnóstico de banco, motores, gravação e espaço.
- `lib/features/settings` consome o serviço injetável e usa o seletor nativo de arquivos e pastas do runner Windows.
- `lib/core/database_startup.dart` conecta a abertura assíncrona do SQLite ao shell inicial e compartilha o serviço com o diagnóstico. A recuperação da fila depende da propriedade exclusiva prevista para a P05.

[SQLite e diretórios de dados](../decisions/0002-sqlite-and-data-directories.md) · [Processos Windows](../decisions/0003-windows-process-runner.md) · [Motores e diagnóstico](../decisions/0004-engine-discovery-and-diagnostics.md)

## Consulta e planejamento da P03

- `lib/domain/catalog` interpreta links e define metadados, seleção, opções de saída e os contratos de persistência.
- `lib/services/catalog` usa EngineManager e ProcessRunner para as consultas. Resolve caminhos físicos e verifica artefatos registrados com FFprobe.
- `lib/data/sqlite/sqlite_catalog_repository.dart` mescla dados de consultas planas e detalhadas, persiste as posições da playlist e registra o lote planejado em transação.
- `lib/features/catalog` fornece ao Início consulta, lista de trabalho virtualizada, prévia e autorização. Downloads exibe a biblioteca SQLite e confere os artefatos locais.

[Consulta e planejamento de destinos](../decisions/0005-catalog-and-planning.md)

O contrato `MediaExpectation` descreve os critérios de saída para inspeção pelo FFprobe. O SHA-256 e a identidade física ligam o resultado estrutural ao arquivo observado. A migração 3 acrescenta atestações em tabela própria sem modificar as migrações 1 e 2. [Contrato e gates da publicação](../decisions/0006-p03-r1-artifact-integrity.md)

## Execução e publicação da P04

- `lib/features/downloads` exige confirmação explícita, encaminha cancelamento e acompanha resultados com Riverpod.
- `lib/domain/execution` define o plano, estados, progresso, intenção e o contrato de persistência.
- `lib/services/execution` orquestra os motores pelo ProcessRunner, seleciona faixas, valida o resultado e publica via handles Windows. Cada tentativa usa staging próprio no destino.
- `lib/data/sqlite/sqlite_execution_repository.dart` reserva a tarefa, persiste a intenção e confirma artefato, atestação e proprietário do caminho em uma transação. A migração 4 é aditiva.

[Execução sequencial e publicação em NTFS](../decisions/0007-p04-execution-and-publication.md)

## Acesso e atualizações na P06

- `lib/services/infrastructure` aplica a configuração de acesso aos comandos do yt-dlp e verifica os pacotes de motores gerenciados.
- `lib/data/sqlite` armazena revisão de acesso, identidades de staging, seleção de motores, intenções de atualização e registros técnicos da migração 13.
- `lib/features/settings` apresenta os controles de acesso, diagnóstico, logs e atualização na coluna existente.

[ADR 0014](../decisions/0014-p06-access-logging-managed-updates.md)

Na P06-R1, o ponto de entrada usa um diário de atualização separado do banco operacional. O conjunto ativo é verificado antes da execução e a saúde usa um SQLite isolado. A migração 14 acrescenta logs tipados da fila e provas de restauração dos motores. [ADR 0015](../decisions/0015-p06-r1-application-activation.md)
