# P04-R4 — Roteiro de homologação da candidata consolidada

**P04-R4 READY FOR ACCEPTANCE**

A homologação manual da candidata integrada depende do proprietário. A confirmação anterior dos fluxos do protótipo e as evidências da candidata visual continuam registradas. [Evidências anteriores](../p04-r4-modern-workspace-native-download/REPORT.md)

| Verificação | Roteiro |
| --- | --- |
| Interface e contadores | Conferir os temas claro, escuro e sistema em 1024 × 768, 1280 × 720 e 1920 × 1080. Exercitar pesquisa, expansão, seleção parcial, configurações por grupo, barra fixa e espaçamento de 14 px. |
| Planejamento | Verificar as opções globais, por playlist e individuais. Conferir a extensão e o caminho reservados para Original, aplicar somente novos e testar o fluxo de conflito com um arquivo de teste. |
| Lote sequencial | Consultar uma playlist autorizada com pelo menos 50 itens. Marcar todos com a playlist recolhida, conferir o contador, iniciar uma vez e observar uma tarefa ativa e as restantes na fila. |
| Interrupção e retomada | Cancelar um lote de teste. Conferir as pendências, reabrir o aplicativo e usar Continuar fila. Conferir que a limpeza conserva a autorização. |
| HTTP 429 | Consultar a evidência automatizada da falha no quinto item, com avanço para o sexto sem repetir o quinto. |
| Conversão e modo Original | Conferir MP3, MP4 e Original com mídia autorizada. Validar extensão, reprocessamento, status e reprodução. Para Original, conferir o arquivo único ou a unificação sem recodificação. |
| Pastas temporárias | Confirmar que staging vazio some após a publicação. Manter arquivos de origem em outro caso e verificar que a pasta permanece. Consultar o resultado da manutenção em Configurações. |
| Biblioteca | Em cópias de teste, mover ou excluir um arquivo publicado, atualizar a biblioteca, conferir o histórico e planejar novo download com o mesmo nome. Manter a tarefa em conflito quando outro arquivo ocupar o destino. Conferir a retenção do registro após desconectar uma unidade de teste. |

A P05 requer homologação formal. [Pacote Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784) · [Relatório](REPORT.md) · [Manifesto](SHA256.json)
