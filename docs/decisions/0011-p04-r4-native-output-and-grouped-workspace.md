# ADR 0011 — Área de trabalho agrupada e saída Original

## Hierarquia e preferências

Os grupos usam o ID gravado na ocorrência ou na tarefa. A posição original ordena os vídeos. O grupo de vídeos individuais usa a ausência de playlist como chave. A rolagem usa construção de widgets sob demanda. A pesquisa revela correspondências sem alterar a seleção ou a expansão prévia. A expansão vive no estado da tela mantida durante a navegação. As preferências do grupo, a lista e a seleção de rascunhos são mantidas no SQLite. A importância de restaurar a expansão após sair do aplicativo pode ser avaliada na homologação.

As opções de um item prevalecem sobre as da playlist. A playlist prevalece sobre as opções globais. A limpeza remove ocorrências elegíveis e usa os registros de visibilidade para tarefas anteriores. A consulta aos estados protegidos e a operação de limpeza continuam transacionais.

## Seleção e publicação

O modo Original aceita fontes diretas HTTPS com identificador de formato válido e codecs conhecidos. Fontes marcadas como protegidas ficam fora da seleção. Áudio anunciado na origem exige uma faixa compatível. As resoluções são ordenadas em ordem decrescente dentro do limite escolhido, seguidas de FPS e bitrate de vídeo. Empates favorecem arquivo único com áudio e usam o ID como desempate. O áudio separado usa bitrate decrescente e ID. Se o maior nível elegível carecer de áudio compatível, o plano fica bloqueado.

Arquivo único conserva o contêiner de origem. Para faixas separadas, H.264, HEVC ou AV1 com AAC usam MP4. VP8, VP9 ou AV1 com Opus ou Vorbis usam WebM. O restante das combinações da lista de codecs conhecidos usa Matroska. A extensão efetiva é parte do plano e da reserva. O FFprobe verifica codecs, duração e resolução, e a leitura do DocType EBML distingue WebM de Matroska. As combinações efetivamente ensaiadas com os motores instalados estão no relatório.

A execução reconsulta as fontes e compara ID, extensão, codec, resolução, FPS e presença de áudio antes de transferir. O MP4 padrão e o MP3 usam seus fluxos existentes. Original usa o arquivo único verificado ou executa `-c:v copy -c:a copy`. A publicação mantém a atestação SHA-256 e a verificação de identidade NTFS. Nova tentativa de unificação usa as faixas com proveniência e SHA-256 gravados.

## Migração

A migração 8 reconstrói `jobs` para aceitar `original` e recria os quatro índices. Chaves estrangeiras ficam suspensas na conexão de migração durante a transação de reconstrução. A transação verifica `foreign_key_check` e `integrity_check` antes de confirmar. A conexão restabelece a verificação de chaves estrangeiras em seguida. As migrações 1 a 7 seguem na ordem original. As opções congeladas em `planned_jobs` registram contêiner, extensão, faixas, áudio esperado e cópia de streams. A atestação registra os codecs publicados.
