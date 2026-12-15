# Revisão independente P07

Três revisores trabalharam em leitura separada sobre o diff local. Os testes, builds e evidências se encontram no [relatório](REPORT.md).

| Especialidade | Achado | Tratamento |
| --- | --- | --- |
| Frontend e acessibilidade | Contraste das ações secundárias, ausência de Enter/Esc na ajuda e overflow com texto ampliado. | Ações usam cores semânticas do tema. A ajuda lista os quatro atalhos. A barra usa ações compactas em larguras reduzidas com texto ampliado. |
| Backend e ciclo de vida | A mensagem interna de fechamento precisava exigir a autorização emitida após a parada e as travas. | A ponte exige a autorização de uso único e conserva os bytes de execução até destruir a janela. O comando P06 de fechar usa a mesma rota. |
| Segurança | Duas janelas podiam observar o clipboard simultaneamente. Uma falha ao persistir a desativação podia rearmar o listener. A deduplicação mantinha o endereço inteiro. | O byte 3 dá propriedade exclusiva. O foco permite transferi-la. A revogação vale imediatamente na sessão. A deduplicação conserva um digest com janela de cinco segundos. |
| Banco de dados | A v15 sintética do laboratório coincidia com a nova migração. Uma notificação podia misturar o evento final com um estado posterior. | A fixture integrada agora evolui de v15 para v16 sintética. A notificação usa a razão persistida do evento terminal e limita o agrupamento a eventos daquela execução. |
| QA | Rajadas de eventos podiam descartar a última alteração. A bandeja podia oferecer continuação em um bloqueio que exigia intervenção. | Um temporizador de uso único agrupa a última alteração. O menu bloqueia a continuação diante de causas que exigem ação na interface e conserva a verificação no executor. |

O desligamento forçado do Windows continua sujeito aos protocolos de recuperação existentes. O sistema pode rejeitar a entrega de uma notificação. Os processos da homologação usam apenas dados sintéticos.
