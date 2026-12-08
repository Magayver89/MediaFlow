# MediaFlow

![MediaFlow](assets/logos/mediaflow.svg)

**DOWNLOAD • CONVERT • PLAY** — Sua mídia, do seu jeito.

Aplicativo desktop Windows x64 em Flutter/Dart para download autorizado, conversão e gerenciamento de vídeos, áudios, playlists e legendas do YouTube. Gratuito, sem anúncios, com processamento local.

## Estado

**P01-R1 APPROVED — READY FOR P02.** A estrutura inicial foi homologada pelo proprietário em Windows x64. Consulte o [aceite da P01-R1](docs/evidence/p01-r1-native-validation/ACCEPTANCE.md).

**P02-R1 READY FOR ACCEPTANCE.** A regressão da P01 e da P02 passou localmente e no GitHub Actions. A homologação manual desta revisão aguarda confirmação do proprietário. [Relatório P02-R1](docs/evidence/p02-r1-review/REPORT.md) · [Registro de aceite](docs/evidence/p02-r1-review/ACCEPTANCE.md) · [Manifesto SHA-256](docs/evidence/p02-r1-review/SHA256.json)

## Desenvolvimento no Windows x64

Use Flutter 3.44.0 estável com Dart 3.12.0 e Visual Studio com a carga de trabalho **Desenvolvimento para desktop com C++**. O diagnóstico do Flutter lista os componentes necessários.

```powershell
flutter doctor -v
flutter pub get --enforce-lockfile
flutter test --no-pub scripts/generate_windows_icon_test.dart
flutter run -d windows
```

Os comandos abaixo validam o código e compilam em modo release a partir da raiz do projeto.

```powershell
dart format --output=none --set-exit-if-changed lib test integration_test scripts
flutter analyze --no-pub
flutter test --no-pub
flutter build windows --no-pub
flutter test --no-pub -d windows integration_test
```

O alvo de compilação é `build/windows/x64/runner/Release/MediaFlow.exe`. Gere o ícone após obter as dependências em um novo checkout e após qualquer alteração aprovada no SVG.

O [workflow Windows x64](.github/workflows/p01-windows.yml) publica o diretório Release completo como artefato `MediaFlow-Windows-x64-P02-R1` após os testes. O pacote inclui `SHA256.json` com o commit do build e o hash de cada arquivo.

Pacote da revisão validada no GitHub Actions. [Baixar MediaFlow-Windows-x64-P02-R1](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097/artifacts/16136822133)

O SQLite é inicializado em segundo plano ao abrir o aplicativo. Se a abertura falhar, o aplicativo informa o problema e mantém a interface disponível. Para verificar o banco novamente ou sondar os motores e o destino, abra **Configurações → Diagnóstico do sistema**. A recuperação da fila fica para a P05, quando houver propriedade exclusiva. [Fontes e licenças dos motores](docs/decisions/0004-engine-discovery-and-diagnostics.md)

## Documentação
- [SPEC](SPEC.md): requisitos.
- [PLAN](PLAN.md): arquitetura e fases.
- [TASKS](TASKS.md): backlog.
- [TESTS](TESTS.md): critérios de aceite.
- [MEMORY](MEMORY.md): decisões.
- [AGENTS](AGENTS.md): instruções para agentes de desenvolvimento.
- [Identidade visual](docs/identity/IDENTITY.md).
- [Arquitetura](docs/architecture/README.md).

## Stack
Flutter Desktop, Dart, Material 3, Riverpod (proposta técnica), SQLite, yt-dlp, FFmpeg, FFprobe, Deno, Inno Setup. Windows 10/11 x64 como alvo inicial. Sem servidor obrigatório.

Use apenas conteúdos cujo download seja autorizado e respeite as condições de acesso e direitos autorais. O aplicativo não promete contornar verificações ou restrições de plataformas.

Versão planejada: 1.0.0. Licença de distribuição ainda não definida.
