# P04-R4 — Área de trabalho agrupada e formato Original

**P04-R4 BLOCKED**

O checkout foi atualizado para a referência oficial `3233abbef1670af640a284a1a7c7e3992d3b9b98`, preservando as capturas locais da P04-R3. Os três arquivos foram conferidos pelo conteúdo e pelos objetos Git. O navegador desta sessão recusou o protocolo `file://`. A conferência interativa local permanece pendente. [Contrato e referências](../../design/p04-r4/README.md)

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

As 34 capturas usam dados sintéticos, ficam na pasta local `capturas/` e têm hashes no manifesto.

## Pacote do GitHub Actions

O workflow validou o commit `bcd65d1aabd256a8ccee4f63f251ba2323d48b29` e publicou `MediaFlow-Windows-x64-P04-R4`. O ZIP baixado foi comparado ao SHA-256 do GitHub. Os hashes, tamanhos e nomes dos 15 arquivos conferiram com o manifesto interno. A inspeção do cabeçalho de `MediaFlow.exe` confirmou PE x64. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821) · [Artefato](https://github.com/Magayver89/MediaFlow/actions/runs/48695647821/artifacts/16479366520) · [Manifesto SHA-256](SHA256.json)
