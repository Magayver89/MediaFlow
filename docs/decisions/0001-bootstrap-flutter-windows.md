# 0001 — Bootstrap Flutter Windows x64

## Ferramentas e dependências

O projeto fixa Flutter 3.44.0 estável e Dart 3.12.0, versões instaladas no ambiente da P01. As dependências diretas externas são `flutter_riverpod` 3.5.0, `flutter_svg` 2.5.1 e `flutter_lints` 6.0.0. Localização e ferramentas de teste vêm do SDK. O `pubspec.lock` fixa a resolução com os hashes publicados e o CI exige essa resolução.

O GitHub Actions usa um runner Windows x64, ações referenciadas pelo SHA do release, permissões de leitura e verificação do cabeçalho PE. As etapas executam formatação, análise, testes, geração do ícone, compilação e integração nativa.

## Aparência e persistência

O domínio expõe uma interface injetável para ler e gravar apenas a escolha de tema. O adaptador usa Dart IO e o diretório de dados local do usuário. A gravação publica a nova preferência a partir de um arquivo temporário no mesmo volume. O aplicativo aplica a escolha após confirmar a gravação e mostra uma mensagem em pt-BR se a operação falhar. O tema do sistema é usado por padrão, inclusive para valores desconhecidos.

A implementação de `SharedPreferencesAsync` para Windows foi avaliada. Nessa versão, o retorno de erro da escrita é descartado pelo adaptador de plataforma. A opção por Dart IO preserva o retorno de falhas e remove da P01 a dependência nativa transitiva que exigia links simbólicos.

O shell usa menu lateral recolhível para janelas estreitas, barra de navegação por ícones em larguras intermediárias e barra expandida em janelas largas. O conteúdo rola verticalmente e respeita a escala de texto do sistema. O SVG aprovado é usado diretamente na interface e rasterizado pelo Flutter para o recurso do executável.

## Fontes

- [Flutter SDK archive](https://docs.flutter.dev/install/archive)
- [Configuração do Windows para Flutter Desktop](https://docs.flutter.dev/platform-integration/windows/setup)
- [flutter_riverpod 3.5.0](https://pub.dev/packages/flutter_riverpod/versions/3.5.0)
- [flutter_svg 2.5.1](https://pub.dev/packages/flutter_svg/versions/2.5.1)
- [flutter_lints 6.0.0](https://pub.dev/packages/flutter_lints/versions/6.0.0)
- [Formato de recursos de ícone do Windows](https://devblogs.microsoft.com/oldnewthing/20231025-00/?p=108925)
