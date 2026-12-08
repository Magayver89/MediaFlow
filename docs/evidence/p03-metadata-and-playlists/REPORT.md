# MediaFlow — P03

**P03 READY FOR REVIEW**

## Aceite da P02-R1

O proprietário confirmou 11 de 11 cenários manuais da P02-R1 e autorizou a P03 a partir de `874f1a567738338cfec488cd648ce13467789d86`. A branch local `main` apontava para esse commit com a árvore limpa. A comparação com o commit `613f5d291c45816b065fb67417c6c0e4997a3340` do CI mostrou diferenças exclusivamente em Markdown e no manifesto de evidências. A falha de autenticação no último pull manual foi relatada pelo proprietário. A confirmação local dos SHAs e da ausência de diferenças de código dispensou revalidação seletiva. [CI da P02-R1](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097)

## Consultas externas autorizadas

O proprietário forneceu um link misto e autorizou as duas consultas. O script `scripts/validate_p03_metadata.dart` executou cada consulta separadamente no Windows usando o mesmo adaptador e o host nativo. O yt-dlp 2026.12.06 leu somente metadados. As saídas foram reduzidas a contagens e códigos de resultado.

| Consulta | Resultado |
|---|---|
| Vídeo individual | PASS. Um item de vídeo. |
| Playlist simplificada | PASS. 50 itens retornados e zero indisponíveis na resposta. |

Os cenários com indisponibilidade, valores ausentes, truncamento e falhas de acesso usam fixtures determinísticas. [Decisão sobre consulta, caminhos e duplicidade](../../decisions/0005-catalog-and-planning.md)

## Interface Windows

As capturas mostram a janela Release em Windows com perfil de teste vazio. A escolha de link misto, a consulta em andamento e o cancelamento, a busca por canal e a seleção preservada são exercitados pelos testes de interface. Os metadados externos são verificados separadamente.

- [Início com o campo de consulta](inicio.jpg)
- [Playlists com a entrada de link](playlists.jpg)
- [Downloads antes de registrar uma tarefa](downloads.jpg)

## Migração e isolamento

A migração 2 é aditiva e transacional. O teste abre um banco da migração 1, registra dados, aplica a migração 2 e confere o histórico da migração inicial, os metadados conhecidos e a tarefa existente.

Uma rodada inicial do teste de navegação abriu o banco do perfil Windows existente e aplicou a migração 2. A inspeção em modo somente leitura confirmou que as três tabelas novas estavam vazias. Os testes de interface passaram a injetar também os provedores da fila e do destino. O banco local não integra as evidências e a migração não foi revertida.

## Limites da fase

O aplicativo registra as tarefas e suas decisões no SQLite. A obtenção, conversão, cópia e publicação de arquivos ficam para as fases seguintes. A publicação deverá revalidar o caminho físico e as decisões de conflito. Caminhos UNC são aceitos quando o Windows consegue resolver o caminho físico e validar a contenção. A validação nativa desta fase usou NTFS local, com junctions e hard links.

O manifesto e o upload excluem `native_assets.json` na raiz do Release. Esse mapa de compilação pode conter caminhos absolutos do ambiente de build. O manifesto de recursos da aplicação em `data/flutter_assets` integra o pacote.

## Validação local

| Verificação | Resultado |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS. Dependências e lockfile preservados. |
| `dart format --output=none --set-exit-if-changed lib test integration_test scripts` | PASS. 61 arquivos. |
| `flutter analyze --no-pub` | PASS. Nenhuma ocorrência. |
| `flutter test --no-pub --reporter expanded` | PASS. 55/55 testes, com 22 cenários da P03. |
| `flutter test --no-pub scripts/generate_windows_icon_test.dart` | PASS. 1/1. Nove quadros idênticos aos recursos do executável. |
| `flutter build windows --no-pub` | PASS. MediaFlow, host, Flutter e SQLite inspecionados como PE x64. |
| `flutter test --no-pub -d windows integration_test` | PASS. 11/11 testes nativos no build Debug. |

## GitHub Actions e pacote

A execução nº 10 concluiu com **SUCCESS** no commit `6cd6b9dbf136b99c4029ece920ad3a958a3b2b60`. O job Windows x64 executou a regressão e publicou 16 arquivos, incluindo o manifesto interno criado no runner. [Execução do workflow](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935) · [Registro do job](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935/job/147438552132)

| Evidência | Valor |
|---|---|
| Arquivo publicado | [MediaFlow-Windows-x64-P03](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935/artifacts/16164208392) |
| ID do artefato | `16164208392` |
| Tamanho do ZIP | 14.238.771 bytes |
| SHA-256 do ZIP informado pelo GitHub Actions | `69ba25fb37912321af8ca0d2ef36fe41b5c244f8f843e22a028a4e86e0e4df28` |
| Manifesto das evidências e dos arquivos do build local | [SHA256.json](SHA256.json) |

A P04 aguarda aprovação formal da P03.
