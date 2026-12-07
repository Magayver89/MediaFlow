# Arquitetura técnica
Consulte PLAN.md na raiz. O pipeline opera localmente: interface Flutter -> fila Dart -> SQLite e adapters de processos externos -> staging -> validação -> publicação. Não usar shell ou armazenar credenciais. Decisões técnicas adicionais devem ser registradas em docs/decisions e referenciadas em MEMORY.md.
