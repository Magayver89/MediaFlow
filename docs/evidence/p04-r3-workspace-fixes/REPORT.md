# P04-R3 — Correções da homologação

A revisão parte de `61cebb6cb90f3e2feca41506d204306e6e04449a`. A homologação manual da P04-R2 identificou falhas de seleção, limpeza, início e alinhamento. O proprietário ainda precisa homologar a nova candidata. [Roteiro de homologação](ACCEPTANCE.md)

## Implementação

- A seleção individual e coletiva usa os mesmos conjuntos de rascunhos e tarefas elegíveis que alimentam os checkboxes, o contador e o botão **Iniciar download (N)**. A pesquisa limita a exibição. **Selecionar somente novos** consulta o planejador e exclui pendências registradas, arquivos válidos, indisponíveis e colisões.
- **Limpar lista** redefine a área de trabalho e informa quantos itens foram removidos e protegidos. Ocultar tarefas com `workspace_hidden_jobs` preserva registros, mídia, histórico e reservas. A reconsulta revela as pendências do vídeo e pode vincular a tarefa da mesma posição e origem. A tarefa recuperada aguarda nova autorização.
- O clique autoriza somente a seleção corrente ou a tarefa indicada. O início verifica e revalida o plano, registra os IDs elegíveis e os encaminha à execução sequencial. Um novo clique emitido pelo mesmo botão antes de ele atualizar é descartado. O diálogo de conflito aceita apenas decisões específicas. Uma substituição se vincula ao caminho e ao SHA-256 observado antes da escolha.
- Em execução local, os IDs autorizados protegem as próximas tarefas do lote. SQLite também protege tentativas ativas e intenções de publicação pendentes. Se outra instância detiver o bloqueio de execução, a limpeza conserva pendentes cujo lote autorizado não pode ser identificado.
- A barra usa controles diretos de seleção e altura mínima comum. Em janelas mais estreitas, quebra em linhas mantendo o alinhamento dentro de cada linha. Temas e identidade visual foram preservados.

As migrações 1 a 7 permanecem iguais. A liberação por mídia válida, o congelamento de opções, as reservas, o controle de execução e a publicação NTFS continuam usando os fluxos existentes. Destinos UNC permanecem bloqueados.

## Verificações locais

| Verificação | Resultado |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter isolado | 126/126 PASS |
| Integração nativa Windows | 14/14 PASS |
| Publicação com processos independentes e NTFS | 9/9 PASS |
| Conversões sintéticas | 10/10 PASS |
| ICO | 1/1 PASS |
| Release Windows | Build concluído e cabeçalho PE x64 verificado |

A limpeza de 49 tarefas pendentes foi exercitada em um banco SQLite isolado. Outros testes verificaram a preservação de arquivo, histórico, lote autorizado, tentativa ativa e publicação incerta. As quatro suítes isoladas preservaram quatro sentinelas por execução e os arquivos correspondentes do perfil original.

O pipeline com origem sintética local produziu MP4 nos modos Automático, com `h264_qsv`, e Qualidade, com `libx264`. Os resultados exercitam a regressão funcional. Os testes determinísticos de cache e fallback também passaram. [Resultados sanitizados](resultados.json) · [Limites de hardware da P04-R2](../p04-r2-performance/REPORT.md)

As capturas com dados sintéticos ficam na pasta local `capturas/` desta evidência. Elas mostram a seleção filtrada, o andamento após início direto e o progresso de conversão simulado na interface. A revisão automática bloqueou o versionamento do PNG gerado. Os hashes das três capturas locais constam no manifesto. [Manifesto SHA-256](SHA256.json)

## GitHub Actions e pacote

O CI compilou e validou a árvore de `a354c9259f85b77cda0f869a9656953daf883b5c`. O manifesto interno cobre 15 arquivos. A conferência confirmou a arquitetura PE x64 do executável e o SHA-256 do ZIP informado pelo GitHub. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403) · [Pacote MediaFlow-Windows-x64-P04-R3](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403/artifacts/16474494412) · [Manifesto SHA-256](SHA256.json)

**SHA-256 do ZIP** `f25370a3be5eeeeabda6291ae14bdf896ede64eb629819ef7243369bdd5d9e70`.

**P04-R3 READY FOR ACCEPTANCE.** A homologação manual e a autorização da P05 aguardam o proprietário. [Roteiro de homologação](ACCEPTANCE.md)
