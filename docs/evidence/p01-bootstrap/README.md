# P01 — Evidências do bootstrap

Execução de 07/12/2026 em Windows 11 x64 (build 26300.10075), Flutter 3.44.0 estável (revisão `559ffa3f75`) e Dart 3.12.0. O `flutter doctor -v` reconheceu o SDK e o dispositivo `windows-x64`. O diagnóstico indicou que o Visual Studio necessário à compilação Windows está ausente.

| Comando ou verificação | Resultado observado |
|---|---|
| `flutter pub get --enforce-lockfile` | Saída 0. Dependências resolvidas conforme o lockfile. |
| `dart format --output=none --set-exit-if-changed lib test integration_test scripts` | Saída 0. 19 arquivos conferidos, 0 alterações. |
| `flutter analyze --no-pub` | Saída 0. `No issues found!` |
| `flutter test --no-pub --reporter expanded` | Saída 0. `+11: All tests passed!` |
| `flutter test --no-pub scripts/generate_windows_icon_test.dart` | Saída 0. O teste gerou o ICO. |
| Inspeção independente do ICO | Saída 0. Python conferiu cabeçalho ICO, diretório de imagens, dimensões, transparência RGBA e CRCs dos PNGs. O .NET `System.Drawing.Icon` abriu o arquivo em 32 × 32. |
| `flutter build windows --no-pub` | Saída 1. Toolchain ausente antes de iniciar a compilação. Nenhum `MediaFlow.exe` gerado. |
| `flutter test --no-pub -d windows integration_test` | Saída 1. O teste não iniciou porque o runner não pôde ser compilado. |
| [Workflow Windows x64](../../../.github/workflows/p01-windows.yml) | Configurado. Sem execução confirmada no GitHub Actions. |

## Cobertura exercitada

- Sete testes de interface com Material 3 e localização pt-BR. Cobre cinco seções, teclado, temas claro, escuro e do sistema, redimensionamento e falhas de leitura e gravação da preferência.
- Viewports lógicos de 360 × 400, 760 × 500, 1100 × 680 e 1920 × 1080. O caso de 360 × 400 com texto a 200% identificou estouro no menu na primeira rodada. A correção permite quebrar rótulos e rolar o menu. A suíte completa passou na nova execução.
- Quatro testes de armazenamento em diretórios temporários. Verificam ausência da preferência, persistência de cada modo entre instâncias, recuperação de valores desconhecidos ou ilegíveis e preservação do destino em caso de falha.

## Ícone Windows

Arquivo local gerado em `windows/runner/resources/app_icon.ico`, com 39.331 bytes. Dimensões dos nove quadros em pixels.

```text
16, 20, 24, 32, 40, 48, 64, 128, 256
SHA-256 42c31d8e1c435f9f1654d6d6af04af55e43761dbd33a2d21b2f3366240bfeb6e
```

O [SVG aprovado](../../../assets/logos/mediaflow.svg) é a fonte da interface e do ICO. A prévia local de 256 pixels foi inspecionada. A verificação do recurso incorporado ao executável depende do build nativo.

## Bloqueio e aceite

O build e a integração nativa reportaram o mesmo erro.

```text
Unable to find suitable Visual Studio toolchain. Please run `flutter doctor` for more details.
```

A P01 está implementada e aguarda validação em um ambiente com a carga de trabalho **Desenvolvimento para desktop com C++**. Ainda falta compilar e abrir o executável x64, verificar o ícone incorporado e a interface nativa, executar a integração e confirmar o workflow. A abertura da P02 depende da revisão e aprovação da P01. [Configuração oficial do Flutter para Windows](https://docs.flutter.dev/platform-integration/windows/setup).
