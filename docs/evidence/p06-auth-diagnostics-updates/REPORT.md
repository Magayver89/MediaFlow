# MediaFlow P06 — Relatório técnico

**P06 BLOCKED** · 14/12/2026

## Base e escopo

O GitHub Desktop executou Fetch e Pull em `main`. O checkout inicial e `origin/main` convergiram em `b1fe517c3f3c46116bb97ffe1664c83b695982b9`. A autorização da P06 acompanha o aceite formal dos 17 cenários da P05-R1. O trabalho desta execução está na árvore local. [Aceite P05-R1](../p05-r1-review/OWNER-ACCEPTANCE.md).

O protótipo HTML da P06 foi aberto via servidor temporário em `127.0.0.1`, com os arquivos públicos de design e a marca. Foram exercitados modo de acesso, escolha da referência, confirmação, erro simulado, filtros de logs, tema, atualização, recusa, fila ativa e restauração. O HTML usa dados sintéticos e serve de referência para a comparação visual do Flutter. [Contrato visual](../../design/p06/README.md).

## Implementação local

- Modos exclusivos de acesso em Configurações. Sem autenticação por padrão, perfil Firefox local autorizado ou arquivo Netscape fornecido pelo usuário. Referência selada por DPAPI, cópia de trabalho com identidade NTFS e verificação de revisão ao autorizar e retomar. O teste solicita um link autorizado e consulta metadados.
- Integração de acesso a catálogo, formatos, transferência e legendas. O prazo persistente do provedor prevalece quando `Retry-After` e erro de autenticação aparecem na mesma saída. O reprocessamento direto com origens preservadas deixa eventual nova consulta de legenda para a operação exclusiva autorizada.
- Diagnóstico local ampliado e logs com categorias tipadas. Filtros, pesquisa, cópia, exportação local e confirmação de limpeza. A migração 13 mantém as migrações 1 a 12 e atribui revisão inicial aos lotes anteriores.
- Catálogo oficial de motores, verificação do digest, assinatura do manifesto yt-dlp quando o verificador local está disponível, PE x64, staging e preparação isolada. A troca do par FFmpeg/FFprobe usa uma seleção SQLite. A restauração implementada usa uma versão gerenciada anterior e revalida identidade, hash e saúde antes da troca.

[Decisão e fontes oficiais](../../decisions/0014-p06-access-logging-managed-updates.md).

## Validações executadas

| Etapa | Resultado local |
| --- | --- |
| Dependências e lockfile | `flutter pub get --enforce-lockfile` concluído |
| Formatação e análise | Formatação sem alterações pendentes. `flutter analyze --no-pub` sem problemas |
| Flutter isolado | 199 testes aprovados. Quatro sentinelas do perfil isolado e do perfil original preservadas |
| ICO | 1 validação aprovada. Quatro sentinelas preservadas |
| Publicação e recuperação NTFS | 13 ensaios aprovados. Quatro sentinelas preservadas |
| Integração nativa Windows | 16 testes aprovados, incluindo os 15 anteriores. Quatro sentinelas preservadas |
| Conversões e bitrate | 10 verificações sintéticas aprovadas |
| Original e legendas | Seis verificações Original e três ensaios de legenda aprovados |
| Migração SQLite | Fixture v12 preenchida preservada, rollback de migração verificado, `integrity_check` sem erros e `foreign_key_check` sem violações |
| Windows Release | Compilado localmente, PE x64, produto MediaFlow, versão `0.1.0+1` |
| Motores gerenciados em perfil isolado | Deno e conjunto FFmpeg/FFprobe ativados em fixtures NTFS de binários previamente validados, com recusa por digest divergente. yt-dlp oficial conferido por SHA-256, assinatura GPG e `--version` |
| Trava de motores | Processos Dart separados confirmaram que o leitor impede a exclusividade de atualização, que a atualização impede o leitor e que o byte da fila é independente |

O SHA-256 do executável Release local é `6640dd42ad782de2d89a7284ef7fb795d124dda802a9b3fb681b95a399cff349`. O manifesto identifica o commit de base e marca o build como feito a partir da árvore de trabalho. [Manifesto local](SHA256.json).

A primeira regressão Flutter revelou que fixtures antigas chegavam à persistência pelas novas telas e pausavam o teste. Os fixtures e a injeção de dependências foram corrigidos e a regressão passou. Uma primeira tentativa de ICO em paralelo encontrou a DLL nativa do Flutter ocupada. A execução sequencial concluiu o ICO e o build. O perfil real permaneceu intacto nas execuções verificadas.

O ensaio online levou o cliente HTTP a pedir a representação `identity`. A consulta JSON é lida sem descompressão implícita e o digest do pacote cobre os bytes efetivamente transferidos.

As consultas públicas dos motores registraram yt-dlp `2026.12.12`, FFmpeg `9.1` e Deno `v2.9.9`. O endpoint de release estável do MediaFlow retornou HTTP 404 na consulta pública. O ensaio do yt-dlp usou o cliente HTTP Dart real e a distribuição assinada. Os ensaios de Deno e FFmpeg/FFprobe usaram ZIPs controlados com binários previamente validados, bancos temporários e diretórios separados. [Resultados estruturados](resultados.json).

## Evidência visual

Foram geradas 11 capturas do widget, com dados sintéticos. O modo inicial foi capturado em 1024 × 768, 1280 × 720 e 1920 × 1080, nos três temas. Logs sanitizados e ausência de release oficial foram registrados em 1920 × 1080. A inspeção conferiu os rádios, a coluna de 640 px, a navegação compacta e os cartões em relação à proposta de design. No Flutter, os registros técnicos e ações dos motores ficam em grupos recolhíveis, e o acesso aparece depois de Desempenho. As imagens locais e dimensões estão no manifesto. A matriz visual completa de atualizações e bloqueios continua em aberto.

## Revisões independentes

Três revisões por especialidade foram realizadas em modo leitura, antes e durante a implementação. Segurança e backend apontaram a corrida de revisão da fonte, a prioridade do prazo HTTP 429, a limpeza de credenciais temporárias e a condição entre criação e gravação na exportação. Arquitetura e SQLite apontaram a necessidade de atestar dependências filhas, validar estrutura ZIP e usar exclusividade também fora da fila. Frontend e QA verificaram a coluna de Configurações, solicitaram controles de modo explícitos, melhorias de feedback durante atualizações e capturas nos tamanhos previstos. Os pareceres foram estáticos e não equivalem a homologação.

## Gates abertos

- A ativação do pacote completo do aplicativo, fechamento e troca consistentes, teste de saúde, rollback binário e compatibilidade de esquema ainda precisam de implementação e ensaio em fixture. A consulta a Releases oficiais está implementada.
- A primeira mudança de motor externo para gerenciado mantém as opções manuais, mas a restauração para esse primeiro conjunto externo ainda precisa de verificação própria. Faltam ensaios integrados de restauração, limpeza do staging em todos os pontos de interrupção e proteção sob operações simultâneas.
- Faltam cenários de interface para ativação, progresso, recusa e recuperação de atualização, assim como a homologação manual de acesso e dos seletores nativos. A seção de logs exporta a página sanitizada exibida. O relatório consolidado de diagnóstico e a cobertura mais ampla de eventos da fila permanecem pendentes.
- CI P06, publicação e verificação dos artefatos `MediaFlow-Windows-x64-P06` e `MediaFlow-Capturas-P06` dependem do fechamento dos gates locais. A sintaxe YAML e os nomes dos artefatos foram conferidos localmente. O SHA remoto continua sendo `b1fe517c3f3c46116bb97ffe1664c83b695982b9`.

[Roteiro de homologação](ACCEPTANCE.md). A P07 permanece condicionada ao aceite formal da P06.
