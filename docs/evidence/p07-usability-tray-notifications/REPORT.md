# MediaFlow P07 — Usabilidade e integração Windows

## Base autorizada

P06-R3 homologada pelo proprietário em 15/12/2026, com 16 cenários. A autorização da P07 e as referências chegaram pelo Pull seguro no GitHub Desktop. A árvore inicial estava limpa e `main` coincidiu com `origin/main` em `0fe2ac0e7c636819155d616bd9ad044a57440cfd`. A sincronização usou texto de acessibilidade e comandos Git. [Aceite do proprietário](../p06-r3-acceptance/OWNER-ACCEPTANCE.md) · [CI homologado](https://github.com/Magayver89/MediaFlow/actions/runs/49578716090)

## Implementação

- Revisão de links por linha, com limite de 64 linhas e 16.384 unidades UTF-16, escopo explícito para cada link misto e deduplicação pelo destino normalizado. A consulta sequencial mantém resultados anteriores e aplica as guardas de publicação, acesso e provedor.
- Monitor de links copiados opcional, com propriedade exclusiva por perfil, descarte de texto não relacionado, sugestão local e preservação do rascunho. O listener Win32 usa eventos e consolida alterações com uma espera única de 500 ms.
- Bandeja nativa com o ícone do aplicativo, restauração da janela, menu ligado à fila existente e saída que aguarda um ponto seguro. A integração exige migrações concluídas e perfil operacional autorizado.
- Notificações opt-in de eventos persistidos, agrupadas por execução, com conteúdo agregado e um marco contra reenvio histórico. A ação do aviso restaura o aplicativo e abre Downloads.
- Duração conhecida no rodapé, contagem de itens sem duração, atalhos locais e ajustes de contraste e largura. A interface mantém as três seções e a barra inferior fixa.
- SQLite v15 aditivo para as preferências. A matriz integrada da P06 usa uma fixture v16 para verificar o mesmo protocolo de mudança de esquema. [ADR 0017](../../decisions/0017-p07-desktop-integration.md)

## Verificações

O protótipo HTML foi exercitado no Edge isolado com apenas o protótipo e o SVG oficial acessíveis via loopback. Cinco grupos cobriram revisão de links, clipboard simulado, duração e pesquisa, atalhos e navegação, e ciclo de vida simulado da bandeja. [Referência P07](../../design/p07/README.md)

As conversões recorrentes usam fontes geradas por FFmpeg e FFprobe reatestados com o manifesto histórico da P02. A rodada local obteve 10 verificações de conversão e bitrate e seis do modo Original. O build local verificou a assinatura PE e o identificador de máquina x64, além da correspondência da DLL com a distribuição Release do Flutter.

Passaram 263 testes Flutter, 21 testes nativos Windows, 13 ensaios de publicação NTFS, nove interrupções de motores, três ensaios de legenda e uma validação ICO. A integração completa conferiu 252 capturas da P06 e 144 da P07. O ensaio nativo mostrou restauração pelo ícone, reinscrição após o evento sintético `TaskbarCreated` e retenção do byte de janela até a saída real do Release.

As capturas locais foram comparadas com as referências P04-R4, P05, P06 e P07. A área de trabalho conserva a navegação, a linha de consulta, os grupos e o rodapé. O diálogo mantém a escolha de escopo visível. A seção de preferências respeita a coluna de 640 px. O limite de contraste levou ao uso das cores semânticas do tema nas novas ações secundárias.

Na rodada direcionada, uma amostra de um segundo do processo Flutter em repouso registrou 0 ms de CPU na resolução do contador do Windows, com RSS de 285.024.256 bytes visível e 286.920.704 bytes na bandeja. O monitor nativo permaneceu desligado nessa medição. A interação do monitor usou uma fonte injetada e os ensaios de mídia empregaram arquivos sintéticos.

A matriz de atualização A–J e a abertura operacional passaram nos perfis isolados. O ponto G foi exercitado pelo laboratório SQLite com WAL. Os três cenários integrados de evolução v15 → v16 sintética passaram, incluindo falha e interrupção, com preservação das sentinelas.

O shell do Windows aceitou a solicitação de notificação sintética. A integração recebeu o evento de abertura injetado e encaminhou a navegação à biblioteca. A exibição e o modo de concentração permanecem entre os cenários de homologação.

As revisões independentes registraram achados de interface, arquitetura, segurança, banco e QA. [Pareceres](REVIEW.md)

## CI Windows e artefatos

O Actions concluiu com sucesso no commit `431822fddafc4d0bebb31bba6710ec21539bfe36`. O pacote foi compilado no runner Windows x64. Os ZIPs foram baixados e seus SHA-256 foram comparados aos digests do Actions. O inventário interno confere os caminhos, tamanhos e hashes de cada membro. Os executáveis e as DLLs do pacote são PE x64. O hash de `flutter_windows.dll` corresponde ao da DLL Release do SDK Flutter 3.44.0. [CI Windows](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301)

| Artefato | Membros atestados pelo manifesto | SHA-256 do ZIP |
| --- | ---: | --- |
| [MediaFlow-Windows-x64-P07](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301/artifacts/16924998190) | 15 | `f7d24d2eaa8f1de78d8e5ec835091a765605994363e69ce5124c1fa2bed6a8c1` |
| [MediaFlow-Capturas-P07](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301/artifacts/16924858258) | 144 | `fda164cb793fa75a146b38fc8c5cd193d933c721c06148d6c63569265c19b064` |

Na cópia baixada conferimos integridade e CRC dos PNGs, dimensões esperadas e ausência de blocos de metadados externos ao inventário permitido. A inspeção visual de amostras das três resoluções e dos três temas confirmou a revisão de links, a oferta do clipboard e as preferências. O pacote local e o hospedado foram atestados separadamente. [Manifesto de evidências](SHA256.json) · [Inventário Release](RELEASE-MANIFEST.json) · [Inventário de capturas](CAPTURES-MANIFEST.json) · [Resultados estruturados](resultados.json)

## Homologação

**P07 READY FOR ACCEPTANCE.** A homologação manual continua pendente. A exibição de notificações depende das preferências do Windows, e os resultados de desempenho descrevem amostras curtas e sintéticas. **P08 LOCKED.** [Roteiro do proprietário](ACCEPTANCE.md)
