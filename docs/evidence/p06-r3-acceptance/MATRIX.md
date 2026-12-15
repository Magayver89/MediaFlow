# Matriz A–J P06-R3

| Ponto | Fronteira comprovada | Antes | Depois | Resultado |
| --- | --- | --- | --- | --- |
| A | intentRegistered | preparing | recovery | PASS |
| B | downloadRegistered | preparing | recovery | PASS |
| C | packageValidated | validated | recovery | PASS |
| D | previousVersionPreserved | validated | recovery | PASS |
| E | provisionalSelection | opening | openingFailed | PASS |
| F | awaitingOperationalProof | opening | openingFailed | PASS |
| G | journal de rollback da migração v15 sintética | transação em curso na cópia | origem v14 preservada | PASS |
| H | operationalProofReceived | opening | openingFailed | PASS |
| I | rollbackProvisional | opening | openingFailed | PASS |
| J | confirmedBeforeCleanup | confirmed | confirmed | PASS |

C e D observam a mesma transação de atestação de pacote e conjunto anterior. F observa a fronteira entre saúde preliminar e prova operacional. G usa a candidata Windows da fixture v15 e o esquema de produção permanece v14.

[Resultados estruturados](resultados.json)
