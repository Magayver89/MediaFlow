# ADR 0012 — Autorizações, staging e biblioteca na P04-R4

O lote congela opções de execução no SQLite, associa os IDs na ordem autorizada e registra o resultado de cada item. A continuação ocorre sob o bloqueio do executor e considera somente itens elegíveis em espera. Ao iniciar o aplicativo, o controlador consulta o estado durável. A execução depende do comando do usuário. A publicação incerta impede retomar o lote até revisão.

A classificação separa HTTP 404, 410 e 429 de falhas de conectividade. HTTP 429 em um vídeo encerra a tentativa daquele item sem solicitar o mesmo vídeo novamente. A fila avança pelo lote autorizado. No modo Original, HTTP 429 na consulta detalhada deixa esse item sem plano e a consulta segue nos demais. Autenticação e verificação humana têm precedência quando aparecem no mesmo diagnóstico e preservam os itens pendentes.

O staging permanece protegido durante a publicação. Para a limpeza final, os ancestrais continuam abertos enquanto o staging é reaberto com acesso de exclusão, sem seguir redirecionamentos. A identidade é verificada no mesmo handle que recebe a disposição de exclusão. O Windows só a aceita quando o diretório está vazio. A manutenção de staging anterior exige registro da tentativa, caminho contido e identidade física gravada. Pastas de versões sem registro de identidade são preservadas.

A biblioteca verifica presença e identidade no volume atestado. A ausência é revalidada sob o bloqueio do executor e em transação que confirma a associação vigente, as reservas e as intenções. A inativação libera o proprietário antigo do caminho e reapresenta o item vinculado como elegível. Histórico, atestações e mídias físicas são preservados. Permissões, volume indisponível e redirecionamentos mantêm o registro ativo.
