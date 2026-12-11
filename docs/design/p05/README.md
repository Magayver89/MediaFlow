# MediaFlow — P05: contrato de evolução visual

Base homologada: `5aff6af7d375dd57dae35f981896b214a2ffe496`. Referência anterior: [P04-R4](../p04-r4/README.md). A P04-R4 foi aprovada formalmente pelo proprietário em 11/12/2026 e a P05 foi autorizada, incluindo a publicação destas referências.

![Tema escuro](workspace-dark.svg)
![Tema claro](workspace-light.svg)

## Instruções
- Abrir [prototype.html](prototype.html) localmente em navegador. Sem rede, dependências externas, execução real ou acesso ao disco. Os botões de simulação são exclusivos do protótipo e não entram no Flutter. O GitHub não executa HTML.
- O HTML reutiliza a composição e CSS da referência P04-R4. O Flutter homologado e suas capturas continuam sendo a referência para todos os elementos não modificados. Os SVGs ilustram o estado ativo a 40%. Não substituir telas inteiras pelo mockup.
- Conservar identidade oficial, navegação Início/Downloads/Configurações, grupos, linhas individuais, opções globais/playlist/item, seleção, pesquisa, tema e barra fixa. Não redesenhar por iniciativa própria. Manter espaçamento de 14 px do diálogo de saída.
- Se a abertura file:// for barrada, usar navegador normal ou servidor de arquivos estáticos de cópias de design vinculado a 127.0.0.1, sem servir banco, repositório inteiro ou segredos. Não desabilitar segurança.

## Alterações visuais aprovadas
| Elemento | Comportamento |
| --- | --- |
| Ação principal na barra fixa | Iniciar download (N) → Pausar → Pausando… → Continuar fila. Transições assíncronas reais. Ao parar, continuar por ação explícita. |
| Botão secundário Parar | Independente, contorno neutro e ícone quadrado. Encerra processos com segurança, não exclui histórico nem pendências. Durante publicação crítica aguarda limite seguro. |
| Progresso de playlist | Percentual numérico destacado no lado direito do cabeçalho, antes do chevron/menu; barra horizontal de 7–8 px logo abaixo. Visível mesmo recolhida, durante pausa e quando outra playlist está ativa. |
| Fórmula | 100 × quantidade concluída com sucesso / total de IDs autorizados para aquela playlist no lote. Denominador congelado, não depende de filtros, expansão, seleção posterior ou limpeza visual. Exibir até uma casa decimal pt-BR; 100% somente se todos os autorizados concluíram. Falhas/cancelamentos não somam ao numerador. Sem autorização, não inventar percentual. |
| Progresso individual | Preservar exatamente layout e semântica P04-R4; não trocar pela porcentagem do grupo. |
| Contadores | Total autorizado, concluídos, baixando, fila, conversão/unificação, falhas e pausas reais. Exemplo: 50 autorizados, 20 concluídos, 5 baixando, 25 na fila = 40%. |
| Configurações | Acrescentar concorrência de downloads 1–5 (padrão 1), conversões independentes (padrão 1). Limites não restringem tamanho da fila. Exibir alterações efetivas, sem prometer capacidades indisponíveis. |
| Legendas | Reutilizar diálogo de opções de saída e detalhes de biblioteca; preferências desativadas inicialmente, oficiais preferenciais, automáticas opcionais, idioma, SRT/VTT, separado/MP4 selecionável/ambos, download independente. Não criar quarto destino de navegação. |

## Dimensões e cores
Preservar tokens P04-R4/identidade: #0F172A, #151F30, #1E293B, #334155, #6366F1, #38BDF8; claro #F8FAFC, branco e #DBE3EE. Percentual 18–20 px semibold, azul de destaque com contraste; verde somente 100% real. Manter cabeçalho compacto, menu 68 px recolhido, espaçamentos 8–16 px, ações 42 px, barra inferior fixa. Permitir quebra em largura reduzida e escala de fonte; não truncar controles primários. Os ícones/miniaturas existentes prevalecem sobre representações simplificadas do HTML/SVG.

## Estados e semântica
Pausa impede novos despachos, preserva lote e pausa transferências quando suportado; conversões podem terminar em ponto seguro, sem afirmar pausa instantânea. Parar cancela processos e conserva origens verificadas e pendências; nunca interromper renomeação/commit no meio sem reconciliação. Retomar exige clique, revalidação e propriedade exclusiva. Bloqueio global desabilita retomada enquanto ativo. O protótipo demonstra estados e percentuais, não implementa a máquina de estados real, retries, acesso ao YouTube, publicação, persistência ou legendas. Seus controles de avanço, falha, bloqueio e reinício são apenas para avaliação. A limpeza e preferências simuladas não substituem regras duráveis: preservar denominadores, configurações congeladas, histórico e autorização. Inicialmente o protótipo mostra um lote sintético já em execução com cinco vagas; o padrão real continua um.

## Aceite visual
Comparar Flutter real com a P04-R4 e estes deltas nas resoluções 1024×768, 1280×720 e 1920×1080, claro/escuro/sistema. Capturar estados vazio, selecionado, ativo com cinco downloads, pausando, pausado, parado, bloqueado, finalizado com falhas e 100%, grupos recolhidos/expandidos, configurações de concorrência e legendas. Verificar duas playlists simultâneas, 20/50 = 40%, falha sem incremento, conclusão com filtro e limpeza, controles acessíveis por teclado, barra fixa e sem overflow. Capturas apenas de widgets com dados sintéticos. Não declarar fidelidade ou execução testada sem evidência. Não iniciar P06 sem aceite formal.
