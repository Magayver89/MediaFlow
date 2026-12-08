# Consulta e planejamento de destinos

A revisão complementar especifica posições esparsas, validade estrutural e identidade de mídia. [ADR da P03-R1](0006-p03-r1-artifact-integrity.md)

## Consulta

Uma lista de domínios e caminhos aceitos identifica vídeos, playlists e links mistos. A URL canônica repassa somente o identificador escolhido. O EngineManager valida o binário configurado antes de o ProcessRunner chamá-lo por caminho absoluto com argumentos separados.

O yt-dlp usa `--skip-download`, `--simulate`, `--dump-single-json`, configurações e plugins externos desabilitados e tentativas automáticas zeradas. Playlists usam `--flat-playlist`. O Deno usado para a extração padrão, quando configurado, é validado por caminho absoluto. A versão homologada passou em consultas separadas de um vídeo e de uma playlist. [Opções oficiais do yt-dlp](https://github.com/yt-dlp/yt-dlp#usage-and-options)

O callback do ProcessRunner entrega blocos UTF-8 decodificados incrementalmente. O adaptador separa stdout estruturado de stderr, descarta a retenção acumulada padrão e limita stdout a 24 MiB e stderr a 64 KiB. A decodificação do JSON validado ocorre em isolate, com limite de 20.000 posições. O tempo limite padrão é de dois minutos e pode ser configurado na composição do serviço. Atingir um limite, receber JSON inválido ou detectar divergência de contagem ou identidade impede o uso dos dados. Os casos de autenticação, verificação humana e HTTP 429 encerram a consulta. Os itens sem ID possuem posição e estado próprios.

## Caminhos e duplicidade

O planejamento preserva Unicode e espaços válidos e usa o título original com a extensão do perfil. A sanitização substitui caracteres proibidos, remove pontos e espaços finais e protege nomes reservados. Nomes vazios, componentes acima de 255 unidades UTF-16 e caminhos acima de 259 unidades geram erro. Nomes editados devem ser um componente válido. A pasta de destino precisa existir, e a subpasta de playlist pode ser planejada antes de existir.

O planejador resolve o destino por caminho físico, rejeita subpastas que escapem por junction ou link simbólico e trata nomes sem distinção de caixa. Quando o volume fornece a identidade nativa, o número de série do volume e o ID do arquivo detectam hard links para o mesmo arquivo. Em compartilhamentos UNC, a resolução física precisa estar disponível para validar a contenção. [Identidade de arquivos Win32](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-file_id_info) · [Resolução de caminhos Win32](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getfinalpathnamebyhandlew)

O SQLite classifica tarefas e candidatos ao reaproveitamento por ID do YouTube, perfil congelado e destino normalizado. A validação de um artefato consulta tamanho e contêiner, stream e propriedades aplicáveis por FFprobe. Parâmetros de legenda ativos fazem parte da identidade do perfil. Para resultados sem confirmação de validade, a interface indica estado desconhecido.

## Persistência

A migração 2 adiciona `catalog_details`, `catalog_playlist_slots` e `planned_jobs`. A estrutura e o SQL da migração 1 foram preservados. A segunda posição de um mesmo vídeo continua representável. Posições sem ID ficam em `catalog_playlist_slots`, com referência nula. Campos ausentes na resposta plana conservam os valores armazenados.

A confirmação revisa o plano antes de gravar. Uma transação imediata revalida a identidade ativa e as reservas de nomes e pastas e registra seleções válidas e contagens de itens adicionados, ignorados e bloqueados. Alterações concorrentes podem bloquear itens individuais, e uma falha de banco desfaz o lote inteiro. As decisões de conflito e a origem de reaproveitamento ficam documentadas para revalidação na publicação. O pipeline da P04 terá de verificar novamente a contenção física, a reserva e a decisão antes de alterar arquivos.
