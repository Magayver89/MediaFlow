# Matriz de interrupções P06-R2

O trabalhador foi encerrado em perfil sintético. Os testes do atualizador usam pacotes completos Windows. O ponto G usa SQLite real com esquema adicional de laboratório.

| Ponto | Fronteira da interrupção | Antes | Após reabertura | Resultado |
| --- | --- | --- | --- | --- |
| A | intentRegistered | preparing | recovery | PASS |
| B | downloadRegistered | preparing | recovery | PASS |
| C | packageValidated | validated | recovery | PASS |
| D | previousVersionPreserved | validated | recovery | PASS |
| E | provisionalSelection | opening | openingFailed | PASS |
| F | awaitingOperationalProof | opening | openingFailed | PASS |
| G | DDL, migration ledger and user_version before COMMIT | migração na cópia em transação | cópia v14, origem selecionada | PASS |
| H | operationalProofReceived | opening | openingFailed | PASS |
| I | rollbackProvisional | opening | openingFailed | PASS |
| J | confirmedBeforeCleanup | confirmed | confirmed | PASS |

C e D observam a mesma transação que registra as duas atestações. A arquitetura seleciona o pacote provisoriamente após a saúde preliminar. F observa a fronteira equivalente antes da prova operacional. G comprova a migração em cópia sintética. A evolução do esquema no aplicativo de produção segue restrita.

[Estados, identidades, SHA-256, SQLite e arquivos preservados](resultados.json)
