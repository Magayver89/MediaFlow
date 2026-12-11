# MediaFlow — referência visual P04-R4

**Referência de composição aprovada para implementação; não é código de produção nem homologação.** Recriação da última proposta interativa apresentada ao proprietário no ChatGPT, com dados de demonstração. O aplicativo final continua em Flutter/Dart, Material 3, pt-BR, Windows x64. Esta pasta não altera código executável, migrações, testes ou gates.

![Referência visual — tela inicial em tema escuro](workspace-dark.svg)

## Como usar

1. Leia também `AGENTS.md`, `SPEC.md`, `PLAN.md`, `TASKS.md`, `TESTS.md`, `MEMORY.md` e a identidade visual.
2. Abra [prototype.html](prototype.html) localmente em um navegador após atualizar o repositório. O GitHub mostra o código HTML, não executa o protótipo. Não há dependências externas, rede ou download real.
3. Use o [SVG](workspace-dark.svg) como referência visual estática. Compare a composição, densidade e hierarquia com a implementação Flutter. O HTML permite testar expansão, seleção, pesquisa, formatos, tema, limpeza e início simulado.
4. Não copie a lógica simulada para produção: ligue os controles aos providers, serviços, SQLite e garantias de execução/publicação já existentes. Os dados de exemplo, contagens parciais e progresso não são evidência de execução.

## Contrato visual

- Menu lateral compacto de 68 px, expansível para aproximadamente 190 px, três destinos: Início, Downloads, Configurações. Ícones com tooltips e rótulos acessíveis.
- Cabeçalho compacto (marca, frase, tema); sem banner gigante. Usar o SVG oficial em `assets/logos/mediaflow.svg`; não redesenhar a identidade.
- Área principal com 24–28 px de margem em janela larga, 12–16 px em compacta; espaçamento de 8–16 px; contornos suaves de 1 px; cantos de 9–12 px; sem sombras pesadas.
- Ordem vertical: título Área de trabalho, campo de link + Consultar, três indicadores discretos (Playlists, Selecionados, Concluídos), formato/qualidade/destino, pesquisa, controles de seleção, grupos, barra inferior.
- Tipografia: Segoe UI ou equivalente nativa; título 23–24 px, texto 13–14 px, metadados 11–12 px. Priorizar legibilidade e contraste; respeitar escala do sistema.
- Cores: fundo #0F172A, painel #151F30, superfície #1E293B, borda #334155, texto #F1F5F9, secundário #94A3B8, seleção #253B62, índigo #6366F1, destaque #38BDF8, ciano #06B6D4, sucesso #4ADE80. Tema claro: #F8FAFC, branco, #EEF2F7, #0F172A, borda #DBE3EE; contraste equivalente. As cores aprovadas em docs/identity/IDENTITY.md prevalecem.
- Botões alinhados e com dimensões consistentes; ação principal destacada, controles de seleção secundários discretos. Barra inferior fixa com Limpar lista e Baixar (N) / Iniciar download (N), seleção e progresso real.
- Grupo com cabeçalho de aproximadamente 60–64 px, checkbox independente, ícone, nome, contadores, expansão e menu. Vídeos em linhas compactas de aproximadamente 48–56 px com miniatura, checkbox, título, canal/duração/formato/qualidade, status e ações. Caminho completo e informações técnicas nos detalhes.
- A lista deve ocupar o espaço disponível e rolar sem mover a barra inferior. Em janela muito pequena, permitir rolagem da área de controles sem overflow. Usar lista virtualizada e estados estáveis; não renderizar milhares de widgets de uma vez.

## Comportamento obrigatório

- Playlists como grupos recolhíveis por playlist_id; vídeos individuais em grupo independente; títulos iguais não fundem grupos. Novos grupos começam recolhidos; o clique no cabeçalho expande/recolhe sem alterar a seleção. Checkbox de grupo com estado parcial; seleção global inclui grupos recolhidos. Pesquisa revela correspondências sem perder a seleção ou o estado anterior de expansão.
- Preservar seleção por item e por grupo, contadores, progresso e configurações; precedência individual > playlist > global. Destino e nome alternativo por playlist. Operações de grupo não alteram tarefas já autorizadas.
- Manter as correções R3: início direto sem confirmação normal, conflito exige decisão específica, clique duplo não duplica, limpeza não apaga arquivo/histórico e preserva tarefas protegidas. Nenhum download automático.
- Formatos: Original — sem conversão, MP4, MP3. Separar modo de saída de qualidade. Manter MP4 como padrão existente; Original selecionado no protótipo apenas para demonstrar a opção nova.
- Original: arquivo único preserva bytes e extensão; faixas separadas somente stream copy com contêiner compatível (MP4, WEBM, MKV conforme validação), sem encoder ou fallback para recodificação. A extensão efetiva deve estar planejada e reservada antes de autorizar o destino. Não confundir com arquivo enviado pelo criador. Preservar SHA-256, FFprobe, identidade, reservas, reprocessamento e publicação NTFS.
- Dados e estados exibidos no Flutter vêm dos serviços reais. Não usar valores fictícios nem simular progresso na aplicação. Preferências de legendas continuam pendentes da P05.

## Checklist de fidelidade visual

Comparar capturas reais do Flutter (widgets com dados sintéticos, sem desktop completo) em 1024×768, 1280×720 e 1920×1080, temas claro e escuro. Verificar lista vazia, grupos recolhidos, grupo expandido, seleção parcial, download, unificação sem conversão, conversão, modo Original e biblioteca. Confirmar espaçamentos, hierarquia, miniaturas, ausência de overflow, barra inferior fixa e controles de teclado. Registrar divergências justificadas, capturas sanitizadas e hashes. Não declarar aceite sem homologação do proprietário. P05 permanece bloqueada.

O HTML e o SVG são fontes de design versionadas manualmente, não capturas de execução, e não substituem os testes Flutter/Windows.
