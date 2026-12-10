# P04-R2 — Área de trabalho unificada

Implementação autorizada pelo proprietário a partir de `bcfec66e48cc539a967e1e90b9b622e715c51fb0`. A candidata de desempenho de referência foi compilada em `d5c14a9b45b9305d7c2f810910984111ff66a3bc`. [Medições de referência](../p04-r2-performance/REPORT.md)

## Navegação e fluxo

- **Início** acumula vídeo e playlists. A escolha em links mistos continua explícita. A lista restaura seleção, opções globais e individuais, pasta, destino e decisão de conflito. Pesquisa e controles de seleção preservam os itens fora do filtro.
- **Início** também exibe a prévia do lote, as tarefas existentes e os indicadores de execução. Uma confirmação autoriza os planos aceitos e as tarefas registradas selecionadas. Os controles de cancelamento e reprocessamento ficam no mesmo contexto. Consultas e navegação podem continuar durante a execução sequencial.
- **Downloads** consulta publicações e tentativas no SQLite. Pesquisa e filtro de formato funcionam sem consulta ao YouTube. Uma inspeção local distingue presença, mudança de conteúdo, troca de identidade física, substituição registrada e identidade desconhecida.
- **Configurações** mantém tema, diagnóstico, motores e opções de desempenho. O logotipo, cores e temas aprovados foram preservados.

## Persistência e controles de publicação

A migração 7 acrescenta a lista e suas opções, inclusive pastas por playlist. O ID do item representa uma ocorrência na área de trabalho. O número original da posição continua disponível como contexto. A confirmação revisita as observações de destinos e origens e registra a associação com a tarefa em uma transação. O lote recebe os IDs dessa confirmação. A limpeza preserva tarefas, tentativas, arquivos e atestações.

As migrações 1 a 6 foram preservadas. O ensaio de migração usa banco v6 criado para teste, com 50 tarefas e registros de tentativa, atestação, publicação, origem preservada e configuração de encoder. O banco do proprietário é protegido pelas sentinelas das suítes. [ADR 0010](../../decisions/0010-p04-r2-unified-workspace.md)

## Limites de hardware, rede e segurança

- **Hardware.** Quick Sync foi exercitado no hardware do proprietário. A validação de referência registrou a incompatibilidade do runtime NVENC testado e a ausência de GPU AMD. Os contadores de uso do bloco VideoEncode e a temperatura ficaram sem confirmação quantitativa. [Relatório anterior](../p04-r2-performance/REPORT.md)
- **Rede e destino.** Os ensaios desta candidata usam mídia sintética e serviços simulados para metadados e transferências. A publicação continua limitada a volumes NTFS locais fixos. Destinos UNC e redirecionamentos permanecem bloqueados.
- **Segurança.** As origens verificadas, as reservas, o SHA-256, a identidade física e a intenção persistente de publicação seguem no pipeline. Uma publicação incerta exige reconciliação. A biblioteca usa o mecanismo de abertura do Windows após conferir a identidade e o conteúdo sob proteção dos handles.

## Regressão local

| Verificação | Resultado |
| --- | --- |
| Dependências fixadas, formatação e análise | PASS |
| Flutter | 117/117 PASS |
| Ícone do executável | 1/1 PASS |
| Integração nativa Windows | 14/14 PASS |
| Publicação e interrupções NTFS | 9/9 PASS |
| Conversões sintéticas | 10/10 PASS |
| Build Windows Release | PE x64 |

As quatro suítes isoladas conferiram quatro sentinelas por execução e preservaram o perfil original. Os testes de migração confirmaram as 50 tarefas do banco de teste. A suíte nativa cobriu confirmação no Início, IDs autorizados, reabertura da lista, consulta e navegação durante execução, cancelamento e reprocessamento. O cenário de biblioteca confirmou um arquivo marcado como substituído e ações de abertura indisponíveis para esse estado. A criação de arquivo, fallback e publicação também receberam cobertura em suítes próprias. [Resultados sanitizados](resultados.json)

No ensaio local do pipeline com fonte FFV1 1080p sintética, o modo Automático Equilibrado selecionou `h264_qsv` e produziu MP4. A configuração de qualidade usou `libx264`. A execução de cache em 1280 × 720 levou 3,882 s na primeira validação e 1,094 s para o mesmo perfil, sem repetir as codificações sintéticas. Trocar para Rápido disparou nova validação real. Um teste determinístico cobre também alterações de driver e executável. Esses números incluem o inventário do Windows. [Medições e contagens](resultados.json)

As capturas foram renderizadas diretamente pelos widgets em perfis temporários. Os links de consulta, títulos, caminhos e telemetria nas capturas são dados da automação. [Lista filtrada](capturas/playlist-filtrada.png) · [Confirmação](capturas/inicio-confirmacao.png) · [Progresso com encoder](capturas/reprocessamento-progresso.png) · [Biblioteca](capturas/biblioteca-local.png)

## GitHub Actions e pacote

O CI Windows x64 concluiu todas as etapas com sucesso para `cc6cc851ee9e113b9c20b0c7c63012b0d8887fa9`. O commit foi publicado pelo conector GitHub em avanço normal de `main`, com a árvore da candidata validada localmente. O ZIP baixado tem 14.615.131 bytes e SHA-256 `7706c8418e2a0e40718e61641f2a35df7fff6d1f2be1565a8edf17c35e0e242b`. A conferência revalidou os 15 arquivos cobertos pelo manifesto interno e identificou `MediaFlow.exe` como PE x64. O manifesto de evidências distingue os conteúdos Git, o pacote hospedado e o Release local. [CI Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044) · [MediaFlow-Windows-x64-P04-R2-Unified](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044/artifacts/16362592514) · [Manifesto SHA-256](SHA256.json)

## Homologação

**P04-R2 READY FOR ACCEPTANCE.** A confirmação manual da candidata integrada e a autorização da P05 aguardam o proprietário. [Roteiro de aceite](ACCEPTANCE.md)
