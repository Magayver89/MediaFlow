# ADR 0007 — Execução sequencial e publicação em NTFS

Data registrada em 08/12/2026.

## Aquisição e execução

A abertura do aplicativo inicializa o SQLite. O pipeline inicia por confirmação em Downloads. Uma trava de arquivo junto ao banco serializa seleções entre instâncias do mesmo perfil. A aquisição da tarefa também muda a linha de `queued` e cria a tentativa em uma transação. Uma única seleção processa seus IDs de forma sequencial. Uma falha global de acesso interrompe a seleção e deixa as tarefas seguintes aguardando.

O yt-dlp recebe o link canônico individual, o formato exato e um nome interno, por argumentos isolados no ProcessRunner. Configurações externas, plugins e componentes remotos são desabilitados. O Deno pode ser fornecido pelo caminho já validado em Configurações. O seletor avalia a maior altura dentro do perfil e prioriza AVC/AAC na mesma altura. O MP3 exige uma faixa de áudio isolada, verifica `libmp3lame` e rejeita taxas sem representação exata. Os motores e as dependências Dart seguem as versões já adotadas.

O FFmpeg remuxa H.264 de 8 bits em formato de pixel 4:2:0, recodifica os demais vídeos para H.264 4:2:0 e usa AAC para áudio de MP4 quando necessário. O pipeline conserva a altura e verifica durações e presença de áudio. Capa e tags Unicode são opcionais. O FFprobe verifica o contêiner e os streams conforme `MediaExpectation`. O SHA-256 e o identificador físico NTFS ligam a inspeção ao arquivo. A inspeção estrutural e a verificação criptográfica dos bytes têm escopos distintos da decodificação completa.

## Publicação e integridade

O destino exige unidade `DRIVE_FIXED` com NTFS, caminho canônico e componentes sem reparse points. Os handles das pastas são mantidos abertos durante a tentativa contra exclusão e renomeação. Cada tentativa cria uma pasta exclusiva no destino. Arquivos de publicação e substituição exigem um único hard link. Os nomes finais permanecem os do plano aprovado, com a extensão correspondente.

Ao publicar, o arquivo validado e o alvo autorizado ficam abertos sem compartilhamento de escrita ou exclusão. O sistema revalida a identidade e os bytes, confirma as reservas e persiste a intenção. O rename usa `NtSetInformationFile`, `FileRenameInformation` e o handle do diretório como raiz, com `ReplaceIfExists` desativado. Um arquivo concorrente no alvo resulta em conflito. A substituição autorizada move a mídia anterior para `anterior.backup` e publica a nova versão com a mesma operação de não sobrescrita. Uma falha após o primeiro rename aciona uma tentativa de restauração também sem sobrescrita. Em caso de disputa pela restauração, o backup permanece acessível para revisão. [Contrato Windows para renomeação por handle](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/ns-ntifs-_file_rename_information) · [NtSetInformationFile](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntsetinformationfile)

O reaproveitamento compara identidade e SHA-256 com o registro e copia bytes a partir do handle protegido para um novo arquivo criado com exclusividade. A cópia passa novamente pelo FFprobe. Uma origem inválida exige revisão do plano.

## Confirmação SQLite e limites

A migração 4 acrescenta `execution_runs` com a intenção persistente, `artifact_path_owners` e `artifact_supersessions`, preservando o SQL das migrações 1 a 3. A confirmação atomiza o registro de sucesso, a atestação, a nova propriedade e a supersessão das associações anteriores. O histórico continua preservado.

Uma falha no banco após publicação mantém a tarefa interrompida e a intenção consultável. O produto só apresenta conclusão após confirmação. A limpeza opcional atua após o commit e exige que os arquivos intermediários ainda correspondam às observações registradas. O backup de substituição, arquivos de identidade incerta e a pasta da tentativa ficam preservados. A opção de manter origens também preserva os intermediários. Destinos UNC e volumes fora do escopo NTFS local são bloqueados. A reconciliação de estados incertos após interrupção e a propriedade exclusiva para recuperação global ficam para a P05.
