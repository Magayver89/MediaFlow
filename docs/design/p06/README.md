# MediaFlow — P06: referências visuais de evolução

Base homologada: `09cce1d281448cc37fc59055d8e8c07ff6266c9f` (Release `035e807c8fc0dc87665b590c94f20bb28e65e58c`). P05-R1 aprovada pelo proprietário em 14/12/2026, com 17 cenários confirmados. P06 autorizada. [Aceite formal](../../evidence/p05-r1-review/OWNER-ACCEPTANCE.md).

Estas referências são uma **proposta de composição para os novos controles**, não uma homologação visual do Flutter nem autorização para alterar áreas existentes. Abrir [prototype.html](prototype.html) localmente; [tema escuro](settings-dark.svg) e [tema claro](settings-light.svg) são vistas estáticas do início da seção nova. Não há rede, acesso a arquivos de autenticação, execução de comandos ou atualização real. Controles de simulação não entram em produção.

## Preservação
- A interface P05-R1 prevalece em Início, Downloads, grupos, progresso, fila e rodapé; conservar [P05](../p05/README.md) e P04-R4. Não criar um quarto destino.
- A tela Configurações atual usa coluna alinhada à esquerda com largura máxima de 640 px, cartões outlined e espaçamentos 12/28 px. Manter Aparência, Diagnóstico do sistema, caminhos, limpeza de staging, Desempenho/concorrência e encoders. Acrescentar seções compatíveis abaixo dos controles existentes, sem redesenhar. O cartão resumido de configurações existentes e atalhos do protótipo apenas contextualizam; não substituem widgets atuais.
- Seguir temas claro/escuro/sistema, fonte e tokens aprovados (#0F172A, #151F30, #334155, #6366F1, #38BDF8; claro #F8FAFC/#FFFFFF/#DBE3EE). Margem externa existente, cartões com raio 10–12, padding 16, ações 36–42 px. Preferir quebra de linha a overflow. SVG mostra recorte ilustrativo de uma seção rolável.

## Novos controles
| Seção | Comportamento |
| --- | --- |
| Autenticação e acesso | Radios mutuamente exclusivos: sem autenticação (default), navegador/perfil autorizado quando suportado, arquivo local autorizado. Campos condicionais; Salvar, Testar acesso, Desconectar. Nunca mostrar conteúdo de cookies, conta, senha ou URL assinada. Mostrar status e motivo em linguagem clara. |
| Diagnóstico e logs | Reutilizar diagnóstico existente e acrescentar status de acesso, filtros e busca em logs já sanitizados, copiar/exportar/limpar com confirmação. Não apagar histórico de fila ou provas. |
| Atualizações | Lista yt-dlp, FFmpeg + FFprobe (conjunto), Deno e MediaFlow; versão instalada/versão disponível somente se comprovadas. Verificar, atualizar, progresso, falha, cancelamento seguro e rollback quando elegível. Confirmar alteração; bloquear instalação/rollback durante execução ou incerteza. Se não houver fonte confiável ou release oficial, mostrar indisponibilidade. |
| Acessibilidade | Labels, foco, navegação por teclado, status em texto e sem depender apenas de cor. |

## Segurança e comportamento
Autenticação não é mecanismo de contorno de bloqueios; acesso somente para conteúdo autorizado. Não solicitar senha nem tentar extrair perfis indisponíveis ou contornar proteção do navegador. Nenhuma leitura de cookies antes de escolha e ação expressa, não misturar modos. Referência de arquivo/perfil não é prova de sessão válida. Desconectar remove configuração local, não encerra a sessão do navegador nem apaga arquivo original. Se a fonte do navegador não for suportada, indicar claramente. Teste explícito usa metadados de conteúdo autorizado e respeita o bloqueio global e prazos existentes.

Atualização somente de origens oficiais/confiáveis, com integridade ancorada em fonte de confiança, validação de versão e arquitetura antes de executar. Nunca substituir componentes externos escolhidos manualmente sem autorização específica. Staging isolado, backup atestado e rollback consistente; FFmpeg/FFprobe nunca ficam misturados entre versões. Não executar atualização durante atividade ou publicação incerta. App sem manifesto/release oficial verificável: informar indisponível e não instalar; validar fluxo com fixtures.

As opções exatas, textos e posições adicionais são proposta inicial, a confirmar pela comparação com a interface real. Sem alteração de código nesta publicação. Se file:// não abrir, usar servidor estático temporário em 127.0.0.1, apenas com os arquivos públicos de referência e marca, sem expor projeto ou dados.

## Gate visual
Conferir em 1024×768, 1280×720, 1920×1080, temas claro, escuro e sistema. Comparar estados sem autenticação, perfil selecionado/indisponível, referência de arquivo (fictícia), teste com falha, logs vazios/filtrados, atualização disponível/em andamento/recusada, rollback, bloqueio por fila ativa e inexistência de release oficial. Capturas somente de widgets com dados sintéticos, em artefato CI separado; não capturar desktop, cookies, perfis reais ou credenciais. Início e Downloads devem continuar iguais à P05-R1. P07 bloqueada até aceite formal.
