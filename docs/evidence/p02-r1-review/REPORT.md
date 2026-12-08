# MediaFlow — Revisão complementar da P02

**P02-R1 READY FOR ACCEPTANCE**

## Evidência fornecida pelo proprietário

A revisão toma como referência `ad25575951aef306a35d83ca8d18bacbe39ae0dc`. O parecer técnico favorável recebido se refere à P02 nesse commit. O [registro de aceite](ACCEPTANCE.md) acompanha a validação da P02-R1.

## P02-R01 — Inicialização

O shell inicia a abertura do SQLite em isolate na primeira exibição da janela. A abertura verifica a integridade, aplica migrações transacionais, consulta a versão e libera a conexão. O app mantém a interface disponível e indica onde verificar o problema se a inicialização falhar.

Chamadas simultâneas de uma mesma instância compartilham a abertura. Entre instâncias, a tentativa dentro do prazo de espera de SQLite trata bloqueios transitórios durante a criação e a ativação de WAL. A revisão preserva a migração inicial, os dados existentes e a preferência de tema da P01. O diagnóstico pode repetir a abertura por ação do usuário.

A abertura e o diagnóstico dispensam a recuperação da fila. Na P05, o agendador deverá assumir propriedade exclusiva para recuperar estados e reconciliar arquivos. Os motores externos permanecem sob acionamento do usuário. [Decisão SQLite](../../decisions/0002-sqlite-and-data-directories.md)

## P02-R02 — Timeout da árvore de processos

O cenário nativo cria um processo pai, um filho e um neto. A fixture emite os três PIDs, e o teste abre os handles enquanto todos estão vivos. Em cada uma das três execuções, o resultado esperado é `timedOut` e o teste confirma que os três handles originais estão sinalizados. Os testes anteriores de cancelamento, saída natural e encerramento do aplicativo proprietário foram preservados. [Decisão ProcessRunner](../../decisions/0003-windows-process-runner.md)

## Ambiente

O projeto conserva Flutter 3.44.0, Dart 3.12.0 e as dependências da P02. A revisão registra no backlog e no plano de testes as condições de consulta e nomes da P03, e as condições de recuperação, legendas independentes e migrações da P05.

## Verificações executadas pelo agente no Windows local

| Verificação | Resultado |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS. Lockfile preservado. |
| `dart format --output=none --set-exit-if-changed lib test integration_test scripts` | PASS. 44 arquivos conferidos, sem alterações. |
| `flutter analyze --no-pub` | PASS. Nenhuma ocorrência. |
| `flutter test --no-pub --reporter expanded` | PASS 33/33. Inclui seis verificações adicionadas nesta revisão, além da regressão existente. |
| `flutter test --no-pub scripts/generate_windows_icon_test.dart` | PASS 1/1. O ICO e os nove quadros incorporados ao Release coincidem com a identidade homologada. |
| `flutter test --no-pub -d windows integration_test` | PASS 11/11. Inclui abertura automática, regressão da P01 e da P02 e o cenário com três timeouts. |
| `flutter build windows --no-pub` | PASS. O aplicativo, o host e as DLLs do pacote foram inspecionados como PE x64. |

O Release local foi recompilado no commit `613f5d291c45816b065fb67417c6c0e4997a3340`. A inspeção do executável confirmou o nome de produto `MediaFlow` e as versões de arquivo e produto `0.1.0+1`. Os 15 arquivos do diretório Release tiveram seus tamanhos e hashes conferidos novamente no disco.

A primeira execução de concorrência reproduziu um `SQLITE_BUSY` com duas aberturas em banco vazio. Após o ajuste, o teste passou em três disputas independentes e confirmou uma única entrada no histórico de migrações em cada banco.

A inspeção após a integração local encontrou zero processos de fixture ativos.

O [CI do SHA de referência](https://github.com/Magayver89/MediaFlow/actions/runs/47985483029) registrou erro de compartilhamento do Windows ao excluir a pasta de fixture depois do cenário de cancelamento e saída natural. A limpeza da suíte agora aguarda até dois segundos apenas para bloqueios transitórios de compartilhamento. As asserções dos processos e as regras do produto foram preservadas.

A primeira execução hospedada da revisão passou no cenário de timeout e falhou ao consultar um PID após o encerramento do proprietário. A execução seguinte expôs a mesma fragilidade em cancelamento e saída natural. Nos três cenários, os testes agora adquirem os handles originais enquanto os processos ainda estão vivos e verificam o sinal de encerramento nesses handles. [Primeira execução](https://github.com/Magayver89/MediaFlow/actions/runs/47988046409) · [Segunda execução](https://github.com/Magayver89/MediaFlow/actions/runs/47988714654)

## GitHub Actions e artefato

A execução automatizada nº 8 concluiu com **SUCCESS** para `613f5d291c45816b065fb67417c6c0e4997a3340`. O job confirmou o build Release PE x64, executou os 11 testes de integração Windows com o build Debug e publicou 16 arquivos, incluindo o manifesto `SHA256.json` gerado no runner. [Resumo da execução](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097) · [Registro do job](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097/job/147218642998)

| Propriedade | Valor |
|---|---|
| Artefato | [MediaFlow-Windows-x64-P02-R1](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097/artifacts/16136822133) |
| ID | `16136822133` |
| Tamanho compactado | 13.826.332 bytes |
| SHA-256 do ZIP reportado pelo GitHub Actions | `ef4b9cc709a1237d6fc69681f470cfe786a81101ded96782becd6e1f719b2268` |

O [manifesto das evidências](SHA256.json) inclui os hashes dos arquivos Release locais e o digest do ZIP registrado pelo GitHub Actions. O manifesto por arquivo do build hospedado acompanha o ZIP. A publicação foi feita como artefato do workflow.
