# 0017 — Consultas múltiplas e integração desktop da P07

## Consultas e sugestões

A revisão aceita até 64 linhas e 16.384 unidades UTF-16. `YoutubeLink` valida URLs e reduz cada entrada aos IDs de vídeo e playlist. A confirmação deduplica por destino e escopo efetivo. Links mistos exigem a escolha explícita de vídeo ou playlist. Alterar a entrada invalida a revisão.

O Catálogo despacha as consultas em sequência. Cada pedido múltiplo passa pela guarda de execução e de publicações incertas, usa a revisão da fonte de acesso capturada no início e reaproveita os prazos do provedor. Os resultados bem-sucedidos são gravados individualmente na lista de trabalho. A alteração de seleção e a autorização de download conservam seus controles existentes.

## Preferências e área de transferência

`settings` possui uma restrição SQLite que aceita somente chaves de caminhos. A migração 15 acrescenta `desktop_preferences`, com três chaves booleanas e ausência de registro equivalente a desativado. As migrações 1–14 conservam o conteúdo histórico. A v15 desta fase é de produção e contém exclusivamente as preferências. A evolução sintética do laboratório P06 passa a usar a v16, com os mesmos três cenários.

Após retenção das travas operacionais da P06, a janela que adquirir o byte 3 de `execution.lock` pode alterar o consentimento do clipboard e inscrever seu HWND em `AddClipboardFormatListener`. O byte 3 é independente dos bytes 0–2 usados por fila, motores e janelas. Outra janela pode obter a propriedade ao receber foco após a liberação. O listener processa `CF_UNICODETEXT` após uma espera única de 500 ms para agrupar eventos consecutivos. A primeira inscrição memoriza somente o número de sequência do Windows e observa as alterações posteriores.

O texto percorre o canal local de forma efêmera. O domínio descarta linhas inválidas e mantém somente os endereços canônicos aptos para oferta. A desativação remove o listener, cancela a espera e limpa a sugestão. O descarte deixa apenas um digest com janela de deduplicação de cinco segundos. Usar link preenche a entrada vazia ou abre revisão conjunta com o rascunho. A confirmação de consulta permanece na interface.

## Janela, fila e notificações

O runner usa `Shell_NotifyIconW` e o ícone oficial do executável. A ação explícita de bandeja e a preferência de minimizar verificam o registro do ícone antes de ocultar a janela. `TaskbarCreated` reinscreve o ícone após a volta do Explorer. Se a reinscrição falhar, a janela é mostrada.

Os comandos usam o `ExecutionController` da janela. A saída com fila ativa pede decisão e aguarda a parada do coordenador. A ponte mantém os bytes 0 e 1 exclusivos até o fechamento real. O processo conserva o byte 2 durante toda a sessão, inclusive oculto. O método nativo de fechamento arma uma autorização de uso único. O botão de fechamento do atualizador usa o mesmo fluxo.

As notificações usam eventos terminais persistidos da fila e contagens agregadas. A ativação da preferência toma o último ID de evento como marco inicial. A sessão consome eventos posteriores uma vez e agrupa playlists concluídas no encerramento ou suspensão daquela execução. A entrega é solicitada ao Windows com respeito ao modo de concentração. Clicar no aviso apenas restaura a janela e abre Downloads.

O canal nativo usa as APIs de desktop do Windows disponíveis no alvo Windows 10/11. A disponibilidade da bandeja e a exibição de notificações dependem do shell e das preferências do sistema. A fusão de eventos da área de transferência conserva a última alteração da janela de 500 ms. Se outro processo detiver a área de transferência naquele instante, uma alteração posterior permite nova leitura.

[Microsoft Learn — Clipboard listener](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-addclipboardformatlistener) · [Microsoft Learn — Shell_NotifyIconW](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw) · [Microsoft Learn — NOTIFYICONDATAW](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/ns-shellapi-notifyicondataw)
