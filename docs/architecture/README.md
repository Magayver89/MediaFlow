# Arquitetura técnica
O [plano de implementação](../../PLAN.md) descreve o pipeline local futuro, da interface Flutter à fila Dart, com SQLite, adaptadores de processos, staging, validação e publicação.

## Estrutura da P01

- `lib/main.dart` inicia o aplicativo dentro do `ProviderScope`.
- `lib/core` reúne o aplicativo Material 3, os temas e o shell responsivo da navegação.
- `lib/domain/settings` contém a preferência de aparência e a interface de persistência em Dart puro. `lib/data` implementa a gravação em disco.
- `lib/features` contém Início, Playlists, Downloads, Histórico e Configurações. O controle da aparência usa Riverpod e injeta o repositório.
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
- `lib/features/catalog` fornece o fluxo de consulta e planejamento a Início e Playlists, com uma lista construída sob demanda. Downloads consulta as tarefas registradas.

[Consulta e planejamento de destinos](../decisions/0005-catalog-and-planning.md)
