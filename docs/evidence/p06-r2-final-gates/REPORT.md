# MediaFlow — P06-R2

**P06-R2 BLOCKED**

O GitHub Desktop concluiu Fetch em `main`. O checkout e `origin/main` coincidiram em `51a39de33a8d42387708bcd0266ff28bc94b3181`, com árvore limpa e sem commits pendentes. A P05-R1 permanece homologada. [Aceite P05-R1](../p05-r1-review/OWNER-ACCEPTANCE.md) · [Relatório P06](../p06-auth-diagnostics-updates/REPORT.md) · [Relatório P06-R1](../p06-r1-completion/REPORT.md)

## Correções da revisão

- **Firefox.** A autorização vincula a identidade física da pasta à revisão de acesso em uma referência DPAPI. A pasta e os ancestrais permanecem protegidos por handles durante o processo. Remoção, troca pelo mesmo caminho e referência antiga sem identidade bloqueiam o uso. O acesso permanece compatível com mudanças internas normais do navegador. Os cinco testes usam diretórios e banco sintéticos.
- **Miniaturas.** Catálogo, SQLite, cache visual e capas reutilizam a mesma política. Somente origens HTTPS autorizadas e caminhos canônicos passam. O cliente anônimo recusa redirecionamentos, limita tempo e tamanho e preserva o placeholder. Seis testes cobrem endereços e armazenamento adulterados, redirecionamento e o caminho até o widget. A biblioteca atual não carrega imagens.
- **Atualização do aplicativo.** Saúde preliminar, abertura provisória e confirmação operacional são estados distintos. O diário preserva os conjuntos e o perfil se a abertura falhar. O desafio vincula a tentativa à versão e ao esquema. O lançador verifica a trava de janela antes de confirmar a seleção. O laboratório real recusou a abertura em outro perfil sintético e recusou a prova de uma candidata encerrada depois de renderizar a janela. A fila fica protegida durante a troca e na recuperação pendente. [ADR 0016](../../decisions/0016-p06-r2-operational-activation.md)
- **Evolução do SQLite.** O proprietário manteve a migração em produção como requisito de aceite. O atualizador prepara uma cópia com backup online, usa a candidata para executar as migrações declaradas e confirma pacote e banco na mesma transação. O ensaio v14 → v15 confirmou que o lançador anterior abre o novo pacote e que o rollback incompatível preserva gravações posteriores. A migração v15 existe apenas no checkout sintético. As migrações 1 a 14 permanecem iguais.
- **Motores.** Dezessete verificações exercitam SQLite e NTFS com pacotes e processos sintéticos. Deno 2.9.8 e FFmpeg/FFprobe 9.1 passaram em sondagens reais a partir de ZIPs locais previamente validados. O ensaio externo de yt-dlp 2026.12.12 baixou somente o binário oficial e conferiu SHA-256, assinatura, PE x64 e sondagem funcional local. O GnuPG real recusou uma cópia adulterada da assinatura antes de qualquer ativação. A restauração manual dos três grupos foi exercitada com cópias locais e recusa de identidade física alterada.
- **Privacidade.** O ensaio injeta marcador sintético em saída de processo, caminho, histórico e intenção de publicação. A tabela técnica e a exportação ficam livres do marcador. A limpeza mantém autorizações, planos, reservas, atestações e o bloqueio de publicação incerta.

## Revisões e evidências

Segurança revisou Firefox, os pontos de entrada de miniaturas e as duas rotas HTTP. Backend revisou a janela de ativação provisória, o vínculo da prova e o handoff por bytes de trava. Banco de dados e QA revisaram o backup com WAL e os testes negativos. Frontend e QA exercitaram acesso e diagnóstico em widgets com dados sintéticos. Uma consulta autenticada revelou que o isolate de parsing capturava o executor injetado. O parser passou a receber apenas os dados necessários e o ensaio foi repetido com sucesso.

A primeira execução do laboratório de atualização encontrou a DLL Debug do Flutter num ZIP Release gerado enquanto outro build usava a mesma área intermediária. Os hashes da DLL identificaram o cruzamento. As recompilações foram serializadas e o script do laboratório passou a conferir o SHA-256 da DLL do SDK em cada pacote.

Os relatórios estruturados discriminam processos reais Windows, serviços simulados e verificações hospedadas. A matriz registra a fronteira de cada interrupção, o diário, os hashes e os objetos preservados. [Resultados](resultados.json) · [Matriz A–J](MATRIX.md) · [Manifesto](SHA256.json) · [Roteiro](ACCEPTANCE.md)

Os pontos A–J foram exercitados em laboratório. Para G, além de interromper um trabalhador SQLite antes do `COMMIT`, o ensaio do atualizador encerrou a candidata v15 durante a transação real de migração, após observar seu journal de rollback. A falha provocada também preservou o banco original e suspendeu a abertura. No primeiro ciclo, `active: null` identifica a instalação local original fora da seleção de pacotes gerenciados. A recuperação de uma abertura provisória mantém a fila suspensa até ação explícita.

A regressão local confirmou 244 testes Flutter, 17 nativos Windows, 13 ensaios NTFS e 1 validação do ICO. As quatro sentinelas permaneceram intactas em cada suíte isolada. FFmpeg e FFprobe executaram 10 verificações de conversão e bitrate, 6 do modo Original e 3 de legendas com dados sintéticos. O Release Windows PE x64 contém 15 arquivos verificados. [Manifesto local](SHA256.json)

As 27 capturas abrangem os estados da R1 e os novos estados sintéticos de acesso, diagnóstico, exportação, progresso e recusa de pacote. A cobertura adicional está concentrada em 1280 × 720 no tema escuro. Permanecem sem matriz visual completa os estados operacionais de atualização, rollback, restauração e bloqueios globais nos três tamanhos e temas. [Roteiro visual](ACCEPTANCE.md)

## GitHub Actions

O CI da R1 passou em `51a39de`. Foram baixados e verificados 15 arquivos do pacote, os executáveis PE x64 e 15 PNGs, com digest, dimensões e tamanhos conferidos. A evidência da R2 identifica separadamente os binários compilados e as suas capturas. [Run R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774) · [Release Windows R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774/artifacts/16880517867) · [Capturas R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774/artifacts/16880692357)

A primeira execução da R2 chegou à integração nativa e falhou ao carregar SQLite no Dart do laboratório. A segunda executou o laboratório SQLite autocontido e falhou ao iniciar as fixtures de interrupção. O runner da revisão passa o diretório temporário de forma explícita e usa a resolução física do caminho para confirmar o isolamento. [Primeira execução](https://github.com/Magayver89/MediaFlow/actions/runs/49548268013) · [Segunda execução](https://github.com/Magayver89/MediaFlow/actions/runs/49551384526)

A matriz visual completa e a homologação do proprietário seguem pendentes. Os resultados dos demais gates estão no relatório estruturado. A P07 aguarda o aceite formal da P06.

A consulta anônima ao endpoint de releases oficiais do MediaFlow retornou HTTP 404 nesta rodada. A verificação do fluxo de atualização do aplicativo utiliza os pacotes de laboratório. [Endpoint consultado](https://api.github.com/repos/Magayver89/MediaFlow/releases/latest)
