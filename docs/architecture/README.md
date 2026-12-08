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
