# MediaFlow — P07: referência de usabilidade

Base homologada: `2ad663d4058610410c73b4afc02c945c0698816f`. Candidata compilada `a6c69322e786cf32a528e12a1a839fffaa508b4a`. P06-R3 aprovada em 15/12/2026 (16 cenários); P07 autorizada. [Aceite formal](../../evidence/p06-r3-acceptance/OWNER-ACCEPTANCE.md).

![Área de trabalho escura](workspace-dark.svg)
![Área de trabalho clara](workspace-light.svg)

Abrir [prototype.html](prototype.html) localmente. É uma proposta de evolução, sem acesso a clipboard, rede, disco, processos, notificações reais ou bandeja nativa. Dados, eventos e menus do Windows são ilustrações. A implementação Flutter homologada prevalece para elementos não modificados. O protótipo não substitui a validação visual nem a execução nativa.

## Preservação
- Conservar as três seções, identidade, rail 68/190 px, campos, indicadores, grupos, seleção, opções de saída, progresso por playlist e por vídeo, rodapé fixo, biblioteca e todos os painéis P06. Ver [P05](../p05/README.md) e [P06](../p06/README.md).
- Manter Configurações com coluna de até 640 px, cartões outlined, espaçamentos 12/28 px, padding 16 px; acrescentar "Comportamento do aplicativo" e atalhos.
- Seguir tokens de cor, tipografia, espaçamentos e contrastes anteriores; ações 36–44 px, margens de 28 px na largura ampla. Não criar novo destino principal.
- Não redesenhar cartões de vídeo, barra de progresso ou tela de atualização.

## Deltas propostos
| Elemento | Comportamento |
| --- | --- |
| Vários links | Ação secundária junto ao campo e Consultar. Diálogo com um link por linha, revisão de válidos/duplicados/inválidos, seleção e decisão vídeo/playlist nos mistos. Só consultar após ação explícita. |
| Link detectado | Aviso discreto sob a entrada; Usar link ou Ignorar. Usar preenche campo vazio ou oferece revisão conjunta se já houver texto. Nunca sobrescrever rascunho nem consultar/baixar sozinho. |
| Duração selecionada | Texto compacto no rodapé, somando somente itens selecionados elegíveis, mesmo recolhidos. Mostrar quantidade sem duração; não tratar desconhecidos como zero. Não confundir duração do conteúdo com ETA. |
| Bandeja | Ação discreta no topo; minimizar para bandeja opcional. Menu nativo com Abrir, Pausar/Continuar, Parar, Sair; ações conectadas ao coordenador existente e desabilitadas quando inaplicáveis. |
| Notificações | Resumos de lote concluído e bloqueios relevantes, sem títulos/URLs/caminhos privados. Ação Abrir apenas restaura/navega. |
| Atalhos locais | Ctrl+L, Ctrl+F, Enter no campo de link, Esc no diálogo; respeitar atalhos de edição, foco, modais e acessibilidade. |

## Defaults propostos e segurança
Monitoramento de clipboard, minimizar para bandeja e notificações começam desativados; são opções persistidas explicitamente. Não ler clipboard antes de opt-in, nem monitorar imagens ou outros formatos. Desativar interrompe imediatamente a observação e remove sugestões não aceitas. Processar localmente e descartar texto não relacionado; não persistir conteúdo bruto, nem enviar por rede ou logs. Extrair apenas URLs reconhecidas, normalizadas por YoutubeLink e deduplicadas por escopo efetivo; impor limites documentados de entrada. Links mistos exigem escolha. Não abrir links automaticamente, não baixar automaticamente e não retomar lote automaticamente.

Minimizar/ocultar conserva a mesma instância, providers, coordenador, locks, janela e tarefa; não simular encerramento. Não ativar inicialização com Windows. Fechar é distinto de minimizar; com execução ativa ou etapa crítica, oferecer cancelar saída ou parar com segurança e sair. Não matar publicação ou atualização crítica. A bandeja não contorna autenticação, prazos, exclusividade ou recuperação. Em caso de falha de integração, manter janela acessível; não deixar processo invisível sem meio de restaurar. Durante saúde, migração e abertura provisória P06 não registrar monitor, tray ou notificações, nem ativar atalhos; preservar protocolo de prova operacional e handoff. A saída deve liberar recursos somente no momento seguro. Não usar notificações como confirmação de êxito sem resultado persistido.

## Aceite
Testar em 1024×768, 1280×720, 1920×1080, temas claro, escuro e sistema. Verificar monitor desligado/ligado, sugestão e descarte, entrada já preenchida, vários links mistos, cancelamento de consulta, duplicidade, duração conhecida/parcial, teclado, bandeja, notificações e configuração. Exercitar minimizar/restaurar, parar e sair, falha de bandeja, bloqueio global e atualização em processos Windows isolados; validar os estados nativos por eventos/asserções, não por captura do desktop. Capturas de UI Flutter exclusivamente de widgets com fixtures, conforme AGENTS.md. Não capturar GitHub Desktop, área de trabalho ou conteúdo real de clipboard. Preservar todas as regressões P06-R3. P08 bloqueada até aceite formal.
