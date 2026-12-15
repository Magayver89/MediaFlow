# P08-D01 — Auditoria de exposição

Em 15/12/2026, o GitHub já informava que `Magayver89/MediaFlow` era público. A auditoria examinou conteúdo já exposto a partir de `54ce4417b302b9e516b3abe5f128171fecf9433a`. Houve um fetch e um pull seguro pela interface do GitHub Desktop, conferidos por SHA. Nenhuma alteração de visibilidade ou reescrita de histórico foi feita durante a auditoria. [Regras de visibilidade do GitHub](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility)

| Superfície | Escopo e resultado |
|---|---|
| Referências | Uma branch no GitHub, sem tags e sem GitHub Releases na coleta. A varredura local incluiu as refs de trabalho, de backup, de acompanhamento e os reflogs. |
| Git atual e histórico | 58 commits e 1.132 blobs alcançáveis no primeiro inventário. A revisão independente incluiu mais sete blobs desconectados. A inspeção usou assinaturas de arquivo e padrões de credenciais, chaves, cookies, bancos e caminhos locais. Os padrões de URLs com credenciais e assinatura em arquivos versionados corresponderam a fixtures. |
| Metadados Git | Dois endereços pessoais distintos em metadados de autoria ou de commit, com ocorrência em histórico público. O contato foi comunicado ao proprietário sem reproduzir os endereços. |
| GitHub Actions | Logs de 43 jobs disponíveis foram lidos e examinados por padrões. Duas correspondências de caminhos corresponderam a contas do runner. A busca não confirmou credenciais nesses logs. |
| Artefatos | 39 ZIPs disponíveis baixados e comparados com o digest publicado na API do GitHub. Foram inspecionadas 1.442 entradas, com leitura e CRC pelo parser ZIP. A busca não encontrou assinaturas SQLite, nomes sensíveis ou correspondências de credenciais no escopo examinado. |
| Capturas | 51 blobs de imagens no Git e 965 ocorrências de imagens em artefatos. Deduplicação por SHA-256 produziu 470 imagens. O OCR nativo do Windows processou as 470; não houve correspondência com os padrões de e-mail, caminhos de perfil pessoal, chaves, tokens ou cookies aplicados. Nenhuma imagem ou texto reconhecido foi publicado por esta auditoria. |
| Dependências | Separação entre componentes redistribuídos, ferramenta de compilação e motores externos. O ZIP candidato inclui avisos extraídos do build Flutter. O inventário de dependências e as pendências de licenciamento constam na documentação de distribuição. |

**Limites.** Padrões e OCR podem deixar escapar valores incomuns, texto pouco legível e dados pessoais que não se enquadrem nos critérios pesquisados. O inventário remoto cobre refs, logs e artefatos disponíveis na coleta. Os incidentes anteriores registrados em documentação foram considerados sem reabrir capturas privadas. Esta coleta não cobre cópias em máquinas de terceiros, caches externos ou recursos removidos do GitHub antes da coleta. Nenhuma credencial adicional foi confirmada para revogação neste exame. [Dependências](../../distribution/DEPENDENCIES.md)

O primeiro commit da P08 utilizou a identidade Git já configurada e acrescentou uma ocorrência de um dos endereços pessoais já presentes na base auditada. O achado foi comunicado ao proprietário. Os commits seguintes desta execução usam identidade neutra, sem alterar a configuração Git do proprietário.

Como conferência adicional, foram examinados os logs de cinco jobs da própria P08 e as nove capturas sintéticas da candidata hospedada final. Nenhum desses exames confirmou correspondências com os padrões de credenciais ou dados pessoais aplicados. [Relatório da candidata](REPORT.md)
