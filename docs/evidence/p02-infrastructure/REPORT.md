# MediaFlow — Evidências da P02

**P02 READY FOR REVIEW**

Validação em 08/12/2026 a partir de `638606ab24e065532e56711d3b8bb366c907cc96`, com Flutter 3.44.0, Dart 3.12.0 e Visual Studio Community 2026 no Windows 11 x64. O escopo é infraestrutura, persistência, processos externos e diagnóstico em Configurações.

## Dependências e esquema

Dependências diretas da P02 fixadas em `sqlite3` 3.5.2, `ffi` 2.2.0 e `path` 1.9.1. O banco temporário de verificação reportou SQLite 3.53.4 e migração 1. As consultas confirmaram WAL, `busy_timeout` de 3000 ms e chaves estrangeiras ativas. A estratégia de distribuição e o motivo da escolha estão no [ADR SQLite](../../decisions/0002-sqlite-and-data-directories.md).

| Tabela | Chaves e restrições relevantes |
|---|---|
| `schema_migrations` | Versão primária, nome único e data de aplicação. |
| `settings` | Chave primária com lista fechada de configurações de caminho. |
| `videos` | ID textual primário, título, canal e duração opcional. |
| `playlists` | ID textual primário. |
| `playlist_items` | Chave composta por playlist e posição, com referências à playlist e ao vídeo. O mesmo vídeo pode aparecer em várias posições. |
| `jobs` | Referências a vídeo e playlist, posição histórica, perfil e destino. Índice parcial único para ID, perfil e destino em estados ativos. |
| `job_attempts` | Referência à tarefa, número único por tarefa e índice parcial que permite uma tentativa aberta. |
| `artifacts` | Referência única à tarefa, tamanho maior que zero, caminho e propriedades efetivas opcionais. |
| `subtitles` | Referência ao artefato, idioma, origem, formato, modo e destino, com unicidade dessa combinação. |

[SQL da migração](../../../lib/data/sqlite/schema.dart) · [Arquitetura](../../architecture/README.md)

## Verificações locais

| Comando ou evidência | Resultado |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS. Resolução validada com o lockfile publicado. |
| `dart format --output=none --set-exit-if-changed lib test integration_test scripts` | 42 arquivos conferidos. |
| `flutter analyze --no-pub` | PASS. Nenhuma ocorrência. |
| `flutter test --no-pub --reporter expanded` | 27 testes passaram na execução local. Os 11 testes da P01 integram esse total. |
| `flutter test --no-pub scripts/generate_windows_icon_test.dart` | PASS 1/1. O ICO mantém o SHA-256 `42C31D8E1C435F9F1654D6D6AF04AF55E43761DBD33A2D21B2F3366240BFEB6E` da P01. A leitura dos recursos PE do Release confirmou os nove quadros incorporados. |
| `flutter test --no-pub -d windows integration_test` | PASS 9/9. A regressão P01 e oito cenários P02 passaram, incluindo encerramento da árvore por cancelamento, saída natural e morte do proprietário, e diagnóstico com SQLite do pacote. |
| `flutter build windows --no-pub` | PASS. Build Release gerado e cabeçalhos PE x64 verificados no aplicativo, no host de processos, na DLL Flutter e na DLL SQLite. |

A suíte em duas entradas nativas chegou ao fim do cenário da P01, mas o Flutter não abriu a segunda conexão de depuração. A suíte combinada executou a regressão da P01 e a infraestrutura da P02 no mesmo runner. A execução isolada anterior da P02 também passou nos sete cenários então registrados.

## Motores reais

Os arquivos de origem foram verificados com SHA-256 fornecido pelos releases oficiais. O utilitário `scripts/validate_p02_engines.dart` consultou somente as versões por meio do ProcessRunner, incluindo uma rodada com o host Release. Os binários de validação ficam fora do Git e do pacote de distribuição.

| Motor verificado | Versão retornada | Origem |
|---|---|---|
| yt-dlp | `2026.12.06` | [Release yt-dlp](https://github.com/yt-dlp/yt-dlp/releases/tag/2026.12.06) |
| FFmpeg | `9.1-essentials_build-www.gyan.dev` | [Release Gyan indicado pelo projeto FFmpeg](https://github.com/GyanD/codexffmpeg/releases/tag/9.1) |
| FFprobe | `9.1-essentials_build-www.gyan.dev` | [Mesmo pacote Gyan FFmpeg Essentials](https://github.com/GyanD/codexffmpeg/releases/tag/9.1) |
| Deno | `2.9.8` | [Release Deno](https://github.com/denoland/deno/releases/tag/v2.9.8) |

## GitHub Actions e artefato

O GitHub Actions concluiu com **Success** no commit de implementação `24d6a822bb7f0afe16a1a165088c007ca370cc9a`. O job executou o build Windows, os testes Flutter, o gerador do ICO e a integração nativa, e publicou o pacote Release. [Execução Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/47984327240)

O artefato contém 16 arquivos, incluindo o `SHA256.json` gerado pelo CI. O log de upload registrou 13.828.336 bytes no ZIP e digest `45C08F39AEFC187FF9993E2FD253D206C6975483231603340795886742A599D6`. [Artefato MediaFlow-Windows-x64-P02](https://github.com/Magayver89/MediaFlow/actions/runs/47984327240/artifacts/16133783170)

O [manifesto das evidências](SHA256.json) identifica o pacote hospedado pelo digest do GitHub e lista os hashes dos 15 arquivos do Release local, dos binários de teste de origem oficial e dos documentos e configurações relevantes.

O início da P03 depende de revisão e aprovação formal da P02.
