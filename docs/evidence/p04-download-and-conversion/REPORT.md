# P04 — Download, conversão e publicação em NTFS

**P04 READY FOR REVIEW**

Execução de 08/12/2026 em Windows x64. Validação automatizada executada pelo agente. A homologação manual da P04 permanece pendente.

## Aceite da P03-R1

O proprietário confirmou 17/17 cenários manuais, os quatro motores configurados, uma consulta real com 50 itens e o registro de 50 tarefas sem ignorados ou bloqueados. A candidata de implementação foi `f69cfdae0ad9493b2875033e1e56e8e42f3e91c9`. A abertura da P04 ocorreu em `166df55cc777b9ed6aec2c990013ffcafd335f32`, com alterações apenas documentais em relação à candidata. **P03-R1 APPROVED — READY FOR P04.** [CI da candidata P03-R1](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086) · [Relatório da P03-R1](../p03-r1-review/REPORT.md)

## Implementação

- Downloads lê os planos persistidos. A execução individual e a seleção sequencial exigem confirmação. O progresso usa eventos do yt-dlp e FFmpeg; a conclusão só aparece após a publicação e o commit. A consulta deixa de mostrar «Novo» para tarefas registradas.
- A seleção de faixas usa a melhor altura dentro do teto do perfil, com preferência por H.264 e AAC na mesma altura. O MP3 usa uma faixa somente de áudio e encerra com diagnóstico se a taxa ou o encoder forem incompatíveis. A P04 mantém as preferências de legendas para a P05.
- O FFprobe valida a estrutura, os streams reais e a capa, a altura, a duração e o áudio esperados. A atestação usa identidade física do NTFS, tamanho e SHA-256. A validação estrutural é distinta de decodificação integral.
- A publicação em NTFS local protege as pastas por handles, confirma a reserva, revalida autorizações vinculadas ao arquivo observado e usa rename nativo sem sobrescrita. A mídia anterior permanece em backup em substituições confirmadas.
- A migração 4 acrescenta tentativas de execução com intenção persistente, propriedade de caminhos e supersessões. A aquisição SQLite e a trava do perfil protegem a seleção. Uma falha após publicação deixa o estado bloqueado para reconciliação. As migrações 1 a 3 conservam seu SQL.

Não houve alterações em `pubspec.yaml` ou `pubspec.lock`. Os motores da validação foram yt-dlp 2026.12.06, FFmpeg e FFprobe 9.1-essentials e Deno 2.9.8. [ADR 0007](../../decisions/0007-p04-execution-and-publication.md)

## Download autorizado e inspeção FFprobe

O proprietário autorizou o vídeo-base individual. O agente executou o pipeline em um banco, staging e destino separados e manteve as origens. As etapas registradas foram consulta, download, unificação, validação, publicação e conclusão. Uma primeira passagem publicou a mídia com aviso de miniatura. Após o ajuste para aceitar a miniatura WebP de origem, a segunda passagem incorporou a capa e concluiu sem avisos.

| Medida | Resultado |
| --- | --- |
| Formato e streams | MP4, H.264 854 × 480, AAC, capa MJPEG com `attached_pic=1` |
| Duração | 366,968 s |
| Tamanho | 29.697.309 bytes |
| SHA-256 | `2f0fcd0bd82b665900de4f5a3ef9653508c7043101a4c172fb67b41d63ae668d` |
| Registro | Tarefa `succeeded`, tentativa `done`, um proprietário do caminho, identidade NTFS e o mesmo SHA-256 do arquivo publicado |

O comando de reprodução usa `scripts/validate_p04_authorized.dart`, uma URL individual autorizada, o diretório de motores confiáveis, o host Windows e um diretório de teste existente e vazio. As 50 tarefas da homologação anterior ficaram fora da execução.

## Conversões sintéticas

O agente executou `scripts/validate_p04_synthetic.dart` com os motores instalados. Os dados foram gerados localmente por filtros FFmpeg. O FFprobe confirmou remux MP4, recodificação VP9 para H.264 sem áudio, unificação de vídeo com áudio independente e MP3 a 320, 192, 128, 224, 144 e 8 kbps. O script verificou capas marcadas como imagem anexada e tags Unicode em MP4 e MP3. A tentativa de 225 kbps foi recusada e a origem ficou preservada. [Saída sanitizada da inspeção](conversoes-sinteticas.json)

## Regressão local e publicação segura

| Área | Evidência automatizada |
| --- | --- |
| Dependências, formatação e análise | `flutter pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed lib test integration_test scripts` e `flutter analyze --no-pub` concluídos com código 0 |
| Suítes Windows | Flutter 92/92, ICO 1/1 e integração nativa 13/13 |
| Executável local | Build Release PE x64, produto MediaFlow 0.1.0+1 e 9 quadros incorporados iguais aos do ICO |
| Formatos e falhas | Seleção por perfil e formato, fallback e formatos incompatíveis; cancelamento e HTTP 429; falhas de conversão, espaço e permissão simuladas com origem preservada |
| Arquivos e concorrência | NTFS real com destino ausente, arquivo concorrente, autorização de substituição, alteração de bytes, junction, hard link, reaproveitamento independente e disputa de reservas |
| Persistência e falhas | Aquisição concorrente, migração a partir da versão 3 e falhas injetadas antes e depois da publicação física. Os cenários injetados ficaram sem sucesso no SQLite. A substituição preservou ambas as tentativas e transferiu a propriedade |
| Interface nativa | Confirmação explícita, progresso, resultado e reabertura em um cenário com adaptador controlado. Regressão da navegação, tema, SQLite, planejamento e árvore de processos Windows |

As suítes Unit, Icon e Native usam o guardião `scripts/test-isolated-windows.ps1`. Cada suíte compara quatro sentinelas e o estado observado do perfil original. [Resultados do isolamento](isolamento.json)

O agente verificou separadamente que um processo com a trava ativa bloqueia a entrada de uma segunda instância antes do acesso ao banco ou aos motores. Após liberar a trava, a segunda instância pôde adquiri-la. A verificação do adaptador yt-dlp usou saída controlada com uma linha fragmentada e uma linha sem métricas e confirmou as duas formas de progresso. [Verificações complementares](verificacoes-complementares.json)

Capturas feitas na integração nativa com um item e um caminho de teste. [Confirmação](confirmacao.png) · [Progresso](progresso.png)

## Distribuição e limites

O GitHub Actions concluiu a execução nº 14 com sucesso no commit `eb717ebb604c4a4b67e6ce5c0f213015ee2349e5`. O workflow publicou o pacote `MediaFlow-Windows-x64-P04` como artefato. [Execução Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911) · [Baixar pacote](https://github.com/Magayver89/MediaFlow/actions/runs/48114415911/artifacts/16192157270)

O agente baixou o ZIP de 14.345.063 bytes, conferiu o SHA-256 `73c541c08301732bea71fcb93c3d4ff7c88df426ce7cfece2c6401e32ef435dd` contra o valor informado pelo GitHub e verificou tamanho e hash dos 15 arquivos listados no manifesto do pacote. O executável do ZIP é PE x64. [Manifesto SHA-256](SHA256.json)

A homologação manual da P04 fica com o proprietário. Destinos UNC ficam bloqueados. A recuperação automática de estados incertos, a conciliação da fila e a execução de legendas aguardam a P05.
