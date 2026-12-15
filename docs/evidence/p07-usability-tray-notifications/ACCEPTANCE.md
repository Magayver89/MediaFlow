# Roteiro de homologação P07

Usar o pacote Windows x64 da candidata e um perfil isolado. Conferir o commit do build e o SHA-256 dos dois ZIPs. O [relatório](REPORT.md) identifica as execuções, os artefatos e as limitações. A aprovação formal pertence ao proprietário.

| Cenário | Resultado esperado |
| --- | --- |
| 1. Consulta individual | Ctrl+L foca o link. Enter inicia a consulta quando o campo está disponível. |
| 2. Vários links | Revisar vídeos, playlists, URL repetida com rastreio e uma entrada inválida. Selecionar o escopo de cada misto. Editar uma linha invalida a revisão. |
| 3. Resultado parcial | Simular 429 individual, falha de um item e bloqueio global. Preservar os sucessos e interromper novos pedidos no bloqueio global. |
| 4. Consentimento | Confirmar as três opções desativadas no perfil novo. Habilitar o monitor em Configurações e verificar a persistência após abrir outra sessão. |
| 5. Clipboard sintético | Usar somente URLs e texto de teste. Confirmar oferta, descarte e revisão conjunta com um rascunho. Verificar que só a confirmação consulta o provedor. |
| 6. Transferência de propriedade | Manter duas janelas no mesmo perfil de teste. Confirmar um monitor ativo. Fechar a janela proprietária e focar a remanescente. |
| 7. Bandeja | Minimizar e restaurar durante trabalho sintético. Conferir a mesma seleção, os progressos e as travas da fila e da janela. |
| 8. Controles da fila | Pausar, continuar e parar pela bandeja. Confirmar que um bloqueio exige ação no fluxo apropriado da interface. |
| 9. Saída segura | Cancelar a saída e repetir com Parar com segurança e sair. Confirmar pendências preservadas e continuação explícita após reabrir. |
| 10. Atualização P06 | Usar o laboratório para reproduzir fechamento, saúde, migração, abertura provisória e recuperação. Confirmar a espera pelo encerramento real de uma janela na bandeja. |
| 11. Notificações | Com a opção habilitada, confirmar um resumo agregado após resultados persistidos. Clicar no aviso deve apenas abrir Downloads. Verificar a opção desligada e o modo de concentração do Windows. |
| 12. Matriz visual | Conferir 1024 × 768, 1280 × 720 e 1920 × 1080 em claro, escuro e sistema. Validar seleção recolhida e filtrada, duração parcial, contraste, Tab, pesquisa e Esc. |

Registrar cenário, resultado, ambiente e versão. Usar capturas exclusivas de widgets com fixtures sanitizadas. O proprietário deve autorizar expressamente o início da P08 após homologar a P07.
