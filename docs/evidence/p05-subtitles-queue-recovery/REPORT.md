# MediaFlow P05 — Legendas, fila e recuperação

**P05 READY FOR ACCEPTANCE**

**Base autorizada** `8c7813da12aa668feb41b743646cbac5d57f0a4a`, descendente da candidata homologada `7033ee842863c5ca933eafac9bfcdc9fe29985a6`. O proprietário confirmou o fetch e o aceite de sete cenários da P04-R4. A homologação da P05 permanece pendente. [Aceite P04-R4](../p04-r4-final-corrections/ACCEPTANCE.md)

## Implementação

- A autorização registra tarefas novas, tarefas previamente planejadas, ordem, ocorrência e limites congelados em uma transação. As migrações 10–12 preservam as migrações 1–9. A fila usa um coordenador por perfil, reivindicação transacional por tarefa e trabalhadores com staging próprio.
- Downloads usam de 1 a 5 vagas. As conversões seguem um limite independente e a alocação depende do modo de encoder, da capacidade de CPU e do espaço de staging. A fila repõe as vagas por ordem de autorização sem depender da conclusão das conversões. **Iniciar**, **Pausar**, **Continuar fila** e **Parar** compartilham a barra fixa e a fila mantém ações individuais.
- O progresso da playlist e do lote usa sucessos confirmados sobre o total autorizado. O cabeçalho identifica o lote, mostra percentual numérico e conserva as barras individuais. Pesquisa e limpeza da lista mantêm a autorização persistida.
- Legendas são opcionais, com preferência de idioma explícita e automáticas mediante opção. A mídia Original e MP3 permitem legenda separada. Em MP4, a faixa selecionável usa cópia de áudio e vídeo. Operações posteriores e publicações laterais recebem confirmação independente da mídia.
- A recuperação verifica exclusividade, atestações, identidade física e intenções. Preserva ambiguidades e pede ação explícita antes de despachar após reinicialização. Retomada parcial depende de comprovação do conteúdo local e da representação HTTP. Os arquivos preservados podem exigir uma nova tentativa se o provedor alterar a representação ou se o encerramento ocorrer antes da atestação pelo escritor.
- O 429 isolado consome a tentativa do item. Um prazo `Retry-After`, limitação generalizada ou bloqueio global suspende novos pedidos. O histórico conserva eventos de controle e motivos associados. [Decisão técnica](../../decisions/0013-p05-queue-subtitles-recovery.md)

## Evidência visual

O protótipo oficial foi aberto antes dos ajustes de interface. O navegador da sessão bloqueou o acesso a `file://`. Um servidor temporário em `127.0.0.1` entregou apenas o protótipo e o SVG público da marca. Foram conferidos expansão, seleção, filtro, continuação, pausa, parada, troca de tema e estado sem autorização. A comparação da interface Flutter usa somente imagens dos widgets com dados de teste. [Referência visual oficial](../../design/p05/README.md)

A comparação em 1024 × 768, 1280 × 720 e 1920 × 1080 preservou a navegação, o cabeçalho compacto e a barra fixa. O grupo recolhido mostra 40% quando 20 de 50 autorizações concluem. A barra do grupo mantém o preenchimento violeta do SVG até a conclusão, quando o indicador fica verde. Em 1280 × 720, a lista rola para revelar os grupos e a barra inferior permanece fixa. O rodapé mantém os controles em uma linha própria para aproveitar a largura disponível e acomodar o resumo do lote. A configuração de legenda fica no diálogo de saída, no menu do vídeo e na biblioteca, conforme o contrato de integração com a interface existente.

## Revisões independentes

| Escopo | Verificações e ressalvas |
| --- | --- |
| Backend e arquitetura | Duas leituras do escalonador, comandos, autorização e 429. Ensaios determinísticos exercitaram lotes de 50/63 e limites 1–5. A revisão reproduziu a perda de uma marca de cancelamento no SQLite em memória e identificou corrida entre pausa e retomada e inversão de reserva de recursos. Foram incluídas correções e testes de regressão. |
| Banco de dados | Comparação das migrações 1–9 com a base, migração de v9 e rollback, integridade referencial, preservação de autorização e recuperação de uma marca de interrupção entre tentativas. |
| Segurança | Revisão da recuperação NTFS, contenção, atestação, bloqueios e exposição de diagnóstico. A revisão reproduziu compartilhamento incompatível de handle na leitura e identificou lacuna na origem do prefixo parcial e conflito entre faixa e legenda separada. O código passou a atestar no handle escritor e a tratar a faixa e o arquivo lateral como reservas independentes. |
| Frontend, UX e QA | Revisão do HTML/SVG e inspeção independente de capturas reais dos widgets. As principais ressalvas trataram de escopo dos contadores, Pausar durante consulta, contraste de Parar e coerência da simulação do estado final. A contagem usa membros do lote, Parar usa a cor de texto da superfície e a fixture executa uma continuação para chegar a 100%. |

## Desempenho

Um lote de 63 itens usou atrasos de transferência/processamento controlados e escrita local de 128 KiB por item. A medição de CPU cobre o processo Dart, incluindo sua inicialização. A métrica de memória é o pico do processo. Cada execução usou um processo e uma vaga de processamento. Nenhum motor de GPU participou da simulação.

| Vagas de download | Lote (ms) | Transferência simulada média (ms) | Processamento simulado médio (ms) | CPU Dart (ms) | Pico de memória (MiB) | Pico de staging (KiB) |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1660 | 24,92 | 15,40 | 125 | 223,45 | 256 |
| 3 | 1024 | 27,52 | 14,68 | 93,75 | 223,48 | 896 |
| 5 | 1031 | 28,48 | 14,84 | 109,38 | 223,30 | 1408 |

A latência de rede, o uso de GPU e o desempenho sustentado durante transferência real não foram medidos. O diagnóstico Quick Sync aprovado permanece aplicável ao equipamento em que foi medido. [Benchmark anterior](../p04-r2-performance/REPORT.md)

## Validação e pacote

| Verificação local | Resultado |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter Unit isolada | 182/182 |
| Integração nativa Windows | 15/15 |
| Publicação NTFS, incluindo quatro encerramentos recuperados na P05 | 13/13 |
| Geração e validação do ICO | 1/1 |
| Windows Release | PASS · Executável e dependências nativas PE x64 · 15 arquivos conferidos |
| Conversões sintéticas e taxa MP3 inválida | 9 ensaios FFmpeg e 1 verificação no domínio |
| Modo Original | 4 unificações com hashes de streams correspondentes e 2 cópias idênticas |
| Legendas sintéticas | 3 ensaios FFmpeg/FFprobe, com preservação de Unicode e dos fluxos de áudio e vídeo nos MP4 |

As quatro sentinelas do perfil isolado e do perfil real permaneceram iguais em todas as suítes. As 49 capturas produzidas pela integração ficam na pasta local de build e seus hashes constam do manifesto. As migrações 1–9, o SVG da marca e as quatro referências P05 conferiram byte a byte com a base autorizada, normalizando apenas as quebras de linha do Git.

Os números da regressão, verificações do pacote e hashes ficam nos resultados estruturados e no manifesto. As verificações técnicas usam fixtures e, para mídia sintética, os motores instalados. O uso real com o provedor e as confirmações da interface no perfil do proprietário fazem parte da homologação manual. [Resultados](resultados.json) · [Manifesto SHA-256](SHA256.json) · [Roteiro manual](ACCEPTANCE.md)

### Pacote Windows hospedado

O GitHub Actions aprovou o commit `d6fd998e8702222027b2a55f74e4018aa4598ea8`. O ZIP baixado tem 14.839.711 bytes e contém o manifesto interno e os 15 arquivos do Release. Foi verificado o SHA-256 de cada arquivo, seu tamanho, o commit do manifesto e o PE x64 do executável, do host de processos e das DLLs nativas. Os registros de isolamento das quatro suítes foram conferidos também no runner hospedado. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037) · [MediaFlow-Windows-x64-P05](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037/artifacts/16713499714)

| Evidência | SHA-256 |
| --- | --- |
| ZIP hospedado | `7bb93550bd658d4d4b52cfba8ee464b99bd2f3b18a94f5793ee7fad2e0f87398` |
| Manifesto interno do ZIP | `689b420251bf840dc4d289a5d41eb023e8387aa6f6c0e62a027e188d7a807cfd` |
| MediaFlow.exe hospedado | `23689bcca1c98bf08c4f8fe91d3805caf9fc25d2dd7700484b9dc06234eff843` |
| MediaFlow.exe local | `5a1ed619e84264fbd2a989dedeabc3231c1c2c08da73aa8cc0a67cf1b1e36f08` |
