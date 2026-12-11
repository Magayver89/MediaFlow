# P04-R4 — Área de trabalho agrupada e formato Original

**P04-R4 READY FOR ACCEPTANCE**

O checkout contém a referência oficial `3233abbef1670af640a284a1a7c7e3992d3b9b98`. Os três arquivos foram conferidos pelo conteúdo e pelos objetos Git. A sessão bloqueou a abertura de `file://`. O proprietário executou a conferência no navegador normal do Windows e confirmou todos os cenários solicitados. [Contrato e referências](../../design/p04-r4/README.md)

## Implementação

- Navegação compacta, cabeçalho sem banner, indicadores de trabalho, seleção pesquisável e barra de ações fixa. O SVG de marca e os temas existentes foram mantidos.
- Grupos por ID de playlist, com posição original, seleção parcial, pesquisa que revela ocorrências e progresso em grupos recolhidos. Os dados anteriores continuam na fila e exigem ação explícita para iniciar.
- Configuração por playlist, com precedência individual, playlist e global. A migração 8 amplia o modo de saída e mantém os vínculos das tarefas, a lista, as reservas e a proveniência.
- Saída Original com MP4, WebM ou MKV planejados antes da reserva. O arquivo único mantém os bytes. As faixas separadas usam stream copy e podem ser reprocessadas a partir das origens verificadas.
- Biblioteca com formato real, modo solicitado, codecs e filtro de processamento. A abertura usa a mesma verificação de caminho, identidade física e SHA-256 que a P04-R3. [Decisão técnica](../../decisions/0011-p04-r4-native-output-and-grouped-workspace.md)

## Matriz local com motores reais

Em Windows x64, uma fonte sintética de 320 × 240, 24 FPS e 3 s foi processada com FFmpeg e inspecionada com FFprobe. Os tempos abaixo incluem a invocação do motor nos ensaios de unificação e conversão. A cópia de arquivo único mede a operação de cópia local. Cada linha representa uma amostra e não mede download, qualidade visual ou desempenho sustentado.

| Ensaio | Contêiner | Tempo | Resultado |
| --- | --- | ---: | --- |
| H.264 + AAC, cópia de streams | MP4 | 299 ms | Codecs, duração e resolução verificados |
| VP9 + Opus, cópia de streams | WebM | 201 ms | Codecs, duração e resolução verificados |
| AV1 + Opus, cópia de streams | WebM | 136 ms | Codecs, duração e resolução verificados |
| H.264 + Opus, cópia de streams | MKV | 63 ms | Codecs, duração e resolução verificados |
| H.264 + AAC, arquivo único | MP4 | 3 ms | SHA-256 idêntico à fonte |
| VP9 + Opus, arquivo único | WebM | 1 ms | SHA-256 idêntico à fonte |
| Recodificação H.264 Medium CRF 18 | MP4 | 317 ms | Arquivo inspecionado pelo FFprobe |

O ensaio adicional de vídeo VP9 legitimamente mudo passou. A matriz usou mídia sintética local. O teste de execução do aplicativo usou uma transferência simulada e verificou publicação NTFS, cópia sem encoder e reprocessamento isolado. [Resultados da matriz](native-matrix.json)

## Verificações e rastreabilidade

- `flutter pub get --enforce-lockfile` terminou com sucesso.
- `dart format --output=none --set-exit-if-changed` e `flutter analyze --no-pub` passaram.
- A suíte Flutter isolada registrou 136 testes aprovados, com o perfil real e as quatro sentinelas inalterados.
- A integração Windows passou em 15/15 e a compilação Windows Release gerou `MediaFlow.exe` PE x64.
- A geração e verificação do ICO passaram em 1/1. Os ensaios de interrupção da publicação NTFS passaram em 9/9. A regressão de conversão passou nos dez cenários do roteiro sintético.
- O teste da migração v7 preenchida verificou `integrity_check`, `foreign_key_check`, chaves estrangeiras ativas, IDs e posições, reserva e preferências. A regressão das 50 tarefas usou um banco temporário, com uma tarefa previamente concluída e 49 pendentes.
- O proprietário forneceu a referência visual. A homologação manual da P04-R4 permanece pendente. [Aceite](ACCEPTANCE.md)

## Comparação visual

As capturas Flutter em 1024 × 768, 1280 × 720 e 1920 × 1080 foram geradas em perfil isolado. A inspeção confirmou a ordem dos controles, a barra fixa de largura integral, as linhas compactas, a seleção parcial e o progresso em grupo recolhido. As medidas e a composição foram comparadas com o SVG versionado. A versão Flutter usa menus e diálogos Material 3 para detalhes, opções do grupo e conflitos. A barra inclui a ação de cancelamento quando a execução está ativa.

As 34 capturas usam dados sintéticos e foram publicadas em `capturas/` no commit `89b7cf77f21d75b96c80fcf659eead766d25d1b6`. A revisão conferiu todos os hashes com o manifesto e confirmou que os dois commits posteriores a `bcd65d1` alteraram apenas documentação, manifesto e imagens. O proprietário relatou a inspeção de seis capturas publicadas e considerou a composição próxima da referência.

## Revisão visual final

O proprietário confirmou expansão e recolhimento, seleção individual, coletiva e parcial, pesquisa, alteração de formato, temas, limpeza e início direto simulado no HTML. No Flutter, a integração Windows e os testes de widgets exercitam os controles correspondentes. O início do protótipo é simulado. O do Flutter usa a seleção autorizada e as verificações de conflito existentes.

| Fluxo confirmado no protótipo | Comportamento verificado no Flutter |
| --- | --- |
| Expansão, recolhimento e seleção | A seleção coletiva funciona com o grupo recolhido. Desmarcar um vídeo produz estado parcial. A expansão é preservada ao navegar. |
| Pesquisa | A consulta revela itens correspondentes e conserva a seleção dos resultados ocultos. |
| Formato e temas | A seleção de Original mostra a explicação e a qualidade. Os temas claro, escuro e do sistema continuam disponíveis. |
| Limpeza e início direto | A limpeza preserva tarefas protegidas. Itens elegíveis podem começar diretamente e conflitos exigem decisão específica. |

A janela de opções ganhou 14 px entre a explicação do modo Original e o campo Qualidade. Os contadores do grupo e da barra usam a flexão correspondente ao valor. Os testes incluem o espaçamento nas três resoluções e o texto singular e plural.

A validação consultou a biblioteca SQLite em WebM e MKV. O arquivo com extensão correspondente e atestação íntegra ficou disponível. A ação de abrir foi bloqueada quando a extensão divergiu, o conteúdo mudou ou o arquivo foi substituído fisicamente. As mídias sintéticas WebM e MKV foram decodificadas com FFmpeg. A disponibilidade do reprodutor associado pelo Windows permanece parte da homologação manual.

Na unificação do modo Original, o teste complementado conferiu a preservação das duas origens após falha e reprocessamento, zero novas transferências, zero chamadas ao inventário de GPUs e uso de `copy` para as faixas. As migrações 1 a 8 e o código de publicação NTFS são idênticos aos da base revisada.

A regressão local dos ajustes passou com 139 testes Flutter, 15 nativos, 9 ensaios de publicação NTFS, 10 casos sintéticos de conversão e a validação do ICO. As dependências travadas, a formatação, a análise e o Release PE x64 também passaram. Foram inspecionadas novas capturas dos ajustes. O manifesto registra seis capturas locais representativas nas três resoluções.

## Pacote do GitHub Actions

O workflow validou o commit `bcd65d1aabd256a8ccee4f63f251ba2323d48b29` e publicou `MediaFlow-Windows-x64-P04-R4`. O ZIP baixado foi comparado ao SHA-256 do GitHub. Os hashes, tamanhos e nomes dos 15 arquivos conferiram com o manifesto interno. A inspeção do cabeçalho de `MediaFlow.exe` confirmou PE x64. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821) · [Artefato](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821/artifacts/16479366520) · [Manifesto SHA-256](SHA256.json)

O CI da base revisada `89b7cf77f21d75b96c80fcf659eead766d25d1b6` também concluiu com sucesso. [CI da base revisada](https://github.com/Magayver89/MediaFlow/actions/runs/48697483385)

O CI da candidata atualizada validou `ee5bb85b9eadd9b309058d8cd3330a0009ae932e`. A primeira tentativa parou na instalação do Flutter porque o runner não disponibilizou `unzip`. A segunda passou no mesmo commit e publicou o pacote atualizado. O ZIP baixado conferiu com o digest do GitHub, seu manifesto interno identifica o commit de compilação e os 15 arquivos foram verificados. A arquitetura PE x64 também foi confirmada. [CI da candidata](https://github.com/Magayver89/MediaFlow/actions/runs/48699460305) · [Artefato atualizado](https://github.com/Magayver89/MediaFlow/actions/runs/48699460305/artifacts/16480502555) · [Manifesto SHA-256](SHA256.json)
