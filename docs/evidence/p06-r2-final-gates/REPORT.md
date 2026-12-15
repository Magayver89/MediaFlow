# MediaFlow — P06-R2

**P06-R2 BLOCKED**

O GitHub Desktop concluiu Fetch em `main`. O checkout e `origin/main` coincidiram em `51a39de33a8d42387708bcd0266ff28bc94b3181`, com árvore limpa e sem commits pendentes. A P05-R1 permanece homologada. [Aceite P05-R1](../p05-r1-review/OWNER-ACCEPTANCE.md) · [Relatório P06](../p06-auth-diagnostics-updates/REPORT.md) · [Relatório P06-R1](../p06-r1-completion/REPORT.md)

## Correções da revisão

- **Firefox.** A autorização vincula a identidade física da pasta à revisão de acesso em uma referência DPAPI. A pasta e os ancestrais permanecem protegidos por handles durante o processo. Remoção, troca pelo mesmo caminho e referência antiga sem identidade bloqueiam o uso. O acesso permanece compatível com mudanças internas normais do navegador. Os cinco testes usam diretórios e banco sintéticos.
- **Miniaturas.** Catálogo, SQLite, cache visual e capas reutilizam a mesma política. Somente origens HTTPS autorizadas e caminhos canônicos passam. O cliente anônimo recusa redirecionamentos, limita tempo e tamanho e preserva o placeholder. Seis testes cobrem endereços e armazenamento adulterados, redirecionamento e o caminho até o widget. A biblioteca atual não carrega imagens.
- **Atualização do aplicativo.** Saúde preliminar, abertura provisória e confirmação operacional são estados distintos. O diário preserva os conjuntos e o perfil se a abertura falhar. O desafio vincula a tentativa à versão e ao esquema. O lançador verifica a trava de janela antes de confirmar a seleção. O laboratório real recusou a abertura em outro perfil sintético e recusou a prova de uma candidata encerrada depois de renderizar a janela. A fila fica protegida durante a troca e na recuperação pendente. [ADR 0016](../../decisions/0016-p06-r2-operational-activation.md)
- **Evolução do SQLite.** Seis verificações em laboratório, além da interrupção real do filho antes de `COMMIT`, comprovam backup incluindo WAL, recusa de backup inválido, migração em cópia, recuperação da cópia e preservação de novas gravações ao reverter. As migrações de produção 1 a 14 permanecem iguais. A vinculação transacional de um novo banco ao pacote e o rollback entre esquemas ainda são gates de produção.
- **Motores.** Dezessete verificações exercitam SQLite e NTFS com pacotes e processos sintéticos. As verificações de Deno 2.9.8 e FFmpeg/FFprobe 9.1 também usam binários previamente atestados e sondagens reais locais. O caso de assinatura de yt-dlp na R2 verifica a recusa da chave pública divergente. Os ensaios locais de restauração manual da R1 permanecem preservados.
- **Privacidade.** O ensaio injeta marcador sintético em saída de processo, caminho, histórico e intenção de publicação. A tabela técnica e a exportação ficam livres do marcador. A limpeza mantém autorizações, planos, reservas, atestações e o bloqueio de publicação incerta.

## Revisões e evidências

Segurança revisou Firefox, os pontos de entrada de miniaturas e as duas rotas HTTP. Backend revisou a janela de ativação provisória, o vínculo da prova e o handoff por bytes de trava. Banco de dados e QA revisaram o backup com WAL e os testes negativos. Frontend e QA exercitaram acesso e diagnóstico em widgets com dados sintéticos. Uma consulta autenticada revelou que o isolate de parsing capturava o executor injetado. O parser passou a receber apenas os dados necessários e o ensaio foi repetido com sucesso.

A primeira execução do laboratório de atualização encontrou a DLL Debug do Flutter num ZIP Release gerado enquanto outro build usava a mesma área intermediária. Os hashes da DLL identificaram o cruzamento. As recompilações foram serializadas e o script do laboratório passou a conferir o SHA-256 da DLL do SDK em cada pacote.

Os relatórios estruturados discriminam processos reais Windows, serviços simulados e verificações hospedadas. A matriz registra a fronteira de cada interrupção, o diário, os hashes e os objetos preservados. [Resultados](resultados.json) · [Matriz A–J](MATRIX.md) · [Manifesto](SHA256.json) · [Roteiro](ACCEPTANCE.md)

Os nove pontos do atualizador foram exercitados interrompendo processos reais com Job Objects. O ponto G encerrou um trabalhador SQLite antes do `COMMIT` e registrou SHA-256, identidade e integridade da origem e da cópia sintética após a reabertura. No primeiro ciclo, `active: null` identifica a instalação local original fora da seleção de pacotes gerenciados. A recuperação de uma abertura provisória mantém a fila suspensa até ação explícita.

A regressão local confirmou 238 testes Flutter, 17 nativos Windows, 13 ensaios NTFS e 1 validação do ICO. As quatro sentinelas permaneceram intactas em cada suíte isolada. FFmpeg e FFprobe executaram 10 verificações de conversão e bitrate, 6 do modo Original e 3 de legendas com dados sintéticos. O Release Windows PE x64 contém 15 arquivos verificados. [Manifesto local](SHA256.json)

As 27 capturas abrangem os estados da R1 e os novos estados sintéticos de acesso, diagnóstico, exportação, progresso e recusa de pacote. A cobertura adicional está concentrada em 1280 × 720 no tema escuro. Permanecem sem matriz visual completa os estados operacionais de atualização, rollback, restauração e bloqueios globais nos três tamanhos e temas. [Roteiro visual](ACCEPTANCE.md)

## GitHub Actions

O CI da R1 passou em `51a39de`. Foram baixados e verificados 15 arquivos do pacote, os executáveis PE x64 e 15 PNGs, com digest, dimensões e tamanhos conferidos. A evidência da R2 identifica separadamente os binários compilados e as suas capturas. [Run R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774) · [Release Windows R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774/artifacts/16880517867) · [Capturas R1](https://github.com/Magayver89/MediaFlow/actions/runs/49541239774/artifacts/16880692357)

A evolução de esquema em produção aguarda integração segura ou aceite expresso da limitação. Os resultados dos demais gates estão no relatório estruturado. A P07 aguarda o aceite formal da P06.
