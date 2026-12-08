# Posições de playlist, estrutura e identidade de artefatos

## Playlists

Na versão 2026.12.06 do yt-dlp, `playlist_count` é o total conhecido e `n_entries` conta os itens extraídos. O yt-dlp atribui `playlist_index` como posição original e pode disponibilizar `requested_entries` para mapear a lista retornada. Campos ausentes conservam a possibilidade de total desconhecido. Campos presentes devem concordar entre a playlist e suas entradas. [Opções da versão homologada](https://github.com/yt-dlp/yt-dlp/blob/2026.12.06/README.md#output-template) · [Código de processamento da playlist](https://raw.githubusercontent.com/yt-dlp/yt-dlp/2026.12.06/yt_dlp/YoutubeDL.py)

Entradas nulas conservam a posição e ficam indisponíveis. Índices verificáveis podem demarcar lacunas internas sem atribuir ID, título ou disponibilidade à posição omitida. A interface informa separadamente os itens recebidos e as posições sem dados. Total declarado sem cobertura até a última posição, contagem extraída incompatível, índices conflitantes ou posições fora do limite recusam o resultado. Com total ausente, a interface indica que o total é desconhecido. Total zero e lista vazia são válidos. Falhas globais de acesso prevalecem sobre o JSON eventualmente recebido. Os limites de bytes, posições e timeout da P03 continuam em vigor.

## Contrato estrutural

`MediaExpectation` descreve formato, tamanho, altura, bitrate efetivo em kbps, duração, codecs esperados e presença de áudio. FFprobe fornece contêiner, tamanho, duração e streams. A duração precisa ser positiva e, quando esperada, admite o maior valor entre 1 s e 2% de diferença. O tamanho indicado pelo FFprobe precisa coincidir com o observado em disco e com a expectativa histórica aplicável. Os bitrates esperados são comparados com a taxa reportada para o stream correspondente, arredondada em kbps. [Entradas e seções do FFprobe](https://ffmpeg.org/ffprobe.html)

MP4 exige vídeo com codec conhecido e dimensão positiva. O demuxer da família MOV/MP4 é conferido junto com `major_brand`, que distingue MP4 de QuickTime, 3GP e M4A. Um stream com `attached_pic=1` representa capa e não satisfaz o requisito de vídeo. Áudio é obrigatório quando o produtor o declara e pode estar ausente em um vídeo legitimamente mudo. MP3 exige stream de áudio MP3, admite capa e recusa vídeo real. Contêiner, codec, ausência ou presença de áudio, resolução, bitrate, duração e tamanho incompatíveis geram estado inválido. Metadados essenciais ausentes, JSON inválido, falha indeterminada do processo ou identidade não comprovada geram estado desconhecido. Um arquivo ausente tem estado próprio. A inspeção estrutural não comprova a decodificação integral.

## Identidade observada

A migração 3 cria `artifact_attestations` para guardar SHA-256 em hexadecimal, identidade física e critérios opcionais por artefato. As migrações 1 e 2 são preservadas. A revisão não cria atestações para o histórico existente. A leitura do catálogo reconhece conflito de identidade quando registros incompatíveis disputam o mesmo caminho ou a mesma identidade física sem prova de que correspondam a conteúdos diferentes.

Cada registro recebe uma avaliação independente. Um arquivo estruturalmente aceitável sem vínculo comprovado com o vídeo fica com validade desconhecida. A prévia captura SHA-256, identidade física, tamanho e data de modificação do alvo autorizado para substituir e da origem escolhida para reaproveitar. A confirmação refaz a prévia e compara as observações. O plano armazena essas observações com a decisão e o caminho. A reserva SQLite continua impedindo concorrência por destino ou identidade física conhecida.

## Requisitos da P04

Antes de publicar, a P04 deve:

1. Confirmar a contenção física do destino e as reservas ativas. Uma autorização de substituição é específica para o destino e para a identidade do arquivo observado. Mudanças exigem revalidação e resolução da divergência antes de escrever.
2. Revalidar a identidade, o SHA-256 e a estrutura da origem antes de reaproveitar.
3. Validar o artefato em staging, estabelecer sua identidade física e SHA-256 e registrar a propriedade atual do arquivo final. Preservar a mídia anterior até haver publicação segura e invalidar associações ativas incompatíveis após substituição autorizada, preservando o histórico.
4. Preparar reconciliação entre publicação física e registro SQLite, incluindo interrupções entre as duas operações. As regras de propriedade exclusiva da fila permanecem no escopo da P05.

Nenhuma cópia, substituição, exclusão, conversão ou publicação de mídia é executada pela P03-R1. A cobertura nativa de caminhos usa NTFS local. A análise de sintaxe e a exigência de resolução física se aplicam a UNC, cuja homologação em compartilhamento de rede continua pendente.
