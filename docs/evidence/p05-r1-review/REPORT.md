# MediaFlow — revisão P05-R1

## Base e reprodução

`Fetch origin` foi concluído no GitHub Desktop em `main`. A pasta de trabalho estava limpa e a referência local coincidiu com `origin/main` em `d32221b4df77f7eda7ff85e287e736c9af3c4ea4`. O pacote P05 de referência foi compilado em `d6fd998e8702222027b2a55f74e4018aa4598ea8`. [CI da base P05](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037)

Em um destino NTFS temporário, um gatilho de teste interrompeu o SQLite no momento de inserir a atestação, depois de publicar o arquivo A. A tentativa preservou a intenção e a origem. Alterei o conteúdo do arquivo publicado apenas nessa fixture para deixar a reconciliação ambígua. A seguir, o teste executou um vídeo de outro lote. Na P05 de referência, o vídeo B retornou `done` e o teste falhou porque esperava `ExecutionIssue.uncertain`. Os motores usados na reprodução foram simulados.

`SqliteAuthorizedQueue.begin()` filtrava as intenções de mídia pelo identificador do lote selecionado. A verificação de legendas já era global nesse método. A execução avulsa com `retryAttempt` e as operações independentes de legenda não passavam por ele. A consulta de recuperação de mídia também exigia associação a lote, de modo que deixava de localizar comprovantes antigos sem essa associação.

## Correção

- O SQLite consulta intenções de mídia e legenda no perfil inteiro. A mesma proteção é chamada antes de iniciar um lote e pelas rotas que podem executar sem abrir um lote. O aplicativo adquire a trava exclusiva, tenta reconciliação comprovável e só prossegue se as intenções restantes estiverem resolvidas.
- O fluxo cobre início, retomada, vídeo individual, reprocessamento, consulta de formatos vinculada ao início, consulta de disponibilidade de legendas e publicação exclusiva de legendas. O escalonador continua suspendendo novos despachos quando uma falha de confirmação surge durante o trabalho.
- Intenções antigas sem lote usam a mesma validação de identidade física, SHA-256, destino e FFprobe quando os comprovantes estão completos. Sem comprovação, o estado mantém o bloqueio e conserva arquivo, reservas, origens e histórico. A recuperação na abertura não despacha a fila. [ADR 0013](../../decisions/0013-p05-queue-subtitles-recovery.md)

## Testes e preservação

| Rota ou condição | Resultado esperado e observado após o ajuste |
| --- | --- |
| Lote B, retomada de B e abertura direta do lote | Bloqueados enquanto A mantém uma intenção incerta. Os dois IDs de B continuam pendentes. |
| Próprio lote, vídeo avulso e início com consulta de formato | Bloqueados. A função de consulta de formato não foi chamada. |
| Reprocessamento | Bloqueado antes de abrir nova tentativa. Os bytes da origem e a tentativa reprocessável foram preservados. |
| Banco preenchido na migração 9 | A migração para v12 mantém a intenção sem lote e bloqueia um lote novo. O conteúdo do alvo fica intacto. |
| Intenção de mídia ou legenda e operações exclusivas de legenda | A consulta de disponibilidade, a publicação separada e a incorporação ao MP4 foram bloqueadas. As contagens de chamadas ao provedor e de comandos dos motores permaneceram em zero. |
| Ambiguidade e outra instância com a trava | O arquivo não comprovado foi preservado. O segundo serviço recebeu `busy` enquanto a primeira instância detinha a trava. |
| Comprovantes completos, com e sem associação a lote | O FFprobe validou o arquivo com identidade atestada e a recuperação confirmou a tentativa. O lote seguinte permaneceu aguardando até ser acionado explicitamente e então concluiu. |

A rodada local passou com 190 testes Flutter, 15 nativos, 13 ensaios NTFS e 1 validação ICO. Também passaram as dependências com lockfile, a formatação, a análise e o Release Windows PE x64. Os ensaios com mídia sintética cobriram nove conversões reais com FFmpeg, uma taxa MP3 rejeitada pelo domínio, seis cenários do modo Original e três de legenda. As quatro suítes verificaram as quatro sentinelas e mantiveram intacto o perfil real. [Resultados estruturados](resultados.json)

O esquema com as migrações 1–12, o logotipo e as referências em `docs/design/p05/` permanecem idênticos à base. A integração nativa gerou 49 capturas de widgets sintéticos. A seleção para revisão contém seis imagens com cinco tarefas ativas e 40% no mesmo quadro, fila pausada, fila parada, tema claro, concorrência e legendas. As imagens são distribuídas em artefato de CI e têm hashes no manifesto. [Manifesto](SHA256.json) · [Roteiro de homologação](ACCEPTANCE.md)
