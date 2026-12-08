# ADR 0008 — Origens preservadas e interrupções de publicação

## Comprovação de origem e reprocessamento

A migração 5 acrescenta `execution_sources` e `execution_retries`. A primeira tabela vincula a tentativa, o vídeo, o perfil e o destino planejado aos formatos de origem, à duração, às faixas efetivas e à identidade física, ao tamanho e ao SHA-256 de cada arquivo. O comprovante só é gravado após o encerramento com êxito dos downloads, com arquivos completos e estrutura compatível verificada pelo FFprobe. A segunda tabela registra a tentativa anterior e a tentativa que produziu os arquivos originais.

Downloads oferece **Tentar converter novamente** para uma tentativa encerrada com falha ou cancelamento, com proveniência registrada e sem intenção de publicação. A ação requer confirmação e adquire uma nova tentativa na mesma tarefa. A abertura da fila mantém as tarefas em seus estados persistidos.

O reprocessamento usa FFprobe e FFmpeg localmente. As origens ficam na pasta anterior e as novas cópias vão para o staging da nova tentativa. Cada cópia é conferida antes da conversão. O plano vigente, a reserva, o destino e a observação de eventual substituição são conferidos novamente. Mudanças na origem ou no destino exigem revisão do planejamento. Uma falha antiga sem comprovante não oferece a ação.

## Integridade da cópia e proteção do destino

O reaproveitamento valida a origem com um handle sem compartilhamento de escrita ou exclusão. Uma cópia independente é criada com exclusividade, e a identidade do arquivo recém-criado é obtida pelo próprio handle de escrita. Antes de aceitá-la, comparam-se identidade, tamanho e SHA-256. O FFprobe lê a cópia sob um handle que impede alterações e renomeações, e a publicação usa o mesmo comprovante. Um evento Windows permite que o isolate de cópia observe o cancelamento entre blocos. [Compartilhamento de arquivos Windows](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew) · [Eventos Windows](https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-createeventw)

A publicação continua por rename nativo, relativo ao handle e com sobrescrita desativada. A rotina confere os atributos dos diretórios protegidos antes dos renames. A confirmação de substituição continua vinculada ao objeto observado. Se outro objeto ocupar o alvo durante a substituição e impedir a restauração, o backup e a nova mídia em staging ficam preservados. A tentativa fica bloqueada.

## Interrupção de processo e evidências

A suíte isolada **Publication** compila um executável auxiliar com os adaptadores de teste. Processos Windows independentes sincronizam-se por barreiras na intenção persistida, no backup, no rename da nova mídia e no commit. A suíte termina o proprietário por handle e consulta o SQLite em nova conexão antes de testar nova execução. Os ensaios também cobrem disputa pelo alvo, junction inserida na janela de substituição, proteção de diretórios e rollback de transação SQLite.

Os resultados caracterizam encerramento abrupto de processo Windows. Perda de energia e falha física do armazenamento ficam fora da cobertura. SQLite e NTFS têm commits distintos. A intenção persistente e os arquivos preservados servem à reconciliação prevista para a P05.

Capturas de evidência vêm do `RepaintBoundary` do aplicativo no teste de integração, com dados sintéticos. Alternativamente, uma captura manual precisa se restringir à janela MediaFlow isolada e ser conferida antes de entrar no repositório. Capturas de tela inteira ficam fora desse procedimento. O pacote Release contém somente os arquivos de execução e seu manifesto.
