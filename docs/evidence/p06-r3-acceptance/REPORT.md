# MediaFlow — P06-R3

A revisão parte de `b196176abb4129539055a46559d1e9b43198059f`, confirmado pelo Fetch no GitHub Desktop sem captura da janela. `main` e `origin/main` coincidiam e a árvore estava limpa. A referência executável da R2 é `38ddad6cc530e2ee6f1a1a2c75568a489f4a339a`. [CI R2](https://github.com/Magayver89/MediaFlow/actions/runs/49555838250) · [Evidências R2](../p06-r2-final-gates/REPORT.md)

## Correções e revisão independente

- **Restauração manual.** Um segundo ciclo de instalação podia herdar a prova de uma origem manual anterior. A falha foi reproduzida com SQLite e arquivos locais. A correção registra a origem atestada para o novo ciclo e remove a prova consumida na mesma transação que preserva o histórico. FFmpeg e FFprobe passam pela verificação de ambos os membros antes da sondagem de restauração.
- **Exclusividade.** A revisão encontrou uma sondagem de versões executada antes da guarda de consulta. O painel passou a sondar os motores dentro da operação protegida pelo executor e pelo estado das publicações. Os pontos de entrada de instalação, rollback e restauração continuam usando a proteção já existente.
- **Interface.** O painel mostra as fases já persistidas no diário, inclusive a confirmação e o rollback. A apresentação reutiliza a composição de Configurações. A suíte espera o diálogo sair da árvore antes de capturar o progresso. A validação observa estados sintéticos via widget e execução física do atualizador em laboratórios separados.
- **Validação após o progresso.** A inspeção da candidata v13 retornou uma falha genérica no teste nativo, enquanto o laboratório pelo CLI reportava a incompatibilidade esperada. O registro de arquivos extraídos passou a transportar para o isolate apenas a referência SQLite e os identificadores. O teste Flutter de regressão usa um callback de progresso ligado a uma porta local e confirma a recusa de esquema antes de executar qualquer candidata.

As revisões independentes de segurança, arquitetura, interface e QA examinaram a linha de seleção dos motores, as travas de fila e janela, as fronteiras do commit e o inventário dos artefatos R2. A prova física usa a transação de ativação de produção com uma espera inserida apenas no banco de ensaio. O arquivo desconhecido mantido ao lado do pacote registrado verifica que a recuperação mantém limites de propriedade. [Matriz dos motores](MOTORES.md) · [Privacidade](PRIVACIDADE.md)

- **Segurança.** Confirmou a ordem da guarda de despacho e a revalidação do conjunto gerenciado. O teste agora cobre FFmpeg com FFprobe implicitamente protegido pelo par e a dependência explícita yt-dlp → Deno.
- **Backend e SQLite.** A revisão distinguiu a trava inicial do banco da transação de ativação. A versão final espera páginas não confirmadas no WAL da fixture e verifica que elas sumiram após o encerramento real. Uma tentativa anterior evidenciou que um trabalhador aguardando somente um `Future` podia encerrar antes do teste da trava. O trabalhador final permanece vivo até ser encerrado pelo Job Object.
- **Interface, QA e privacidade.** A janela de recuperação passou a herdar o tema do aplicativo e o botão de restauração usa cores secundárias da identidade. A grade verifica texto e superfície, e a navegação por teclado foi exercitada na combinação 1920 × 1080 em tema sistema. O painel lê o diário na montagem e após suas ações. Uma mudança feita em outra janela aparece após nova consulta ou reabertura. A revisão confirmou o escopo de privacidade dos ZIPs e recomendou a lista exata de PNGs antes da publicação.

As sondagens locais de rollback e restauração passaram nos três grupos usando cópias dos binários atestados já instalados. O rollback físico troca conjuntos de mesma versão com identidades distintas. Os testes de decisão cobrem também mudança de versão e falha de sondagem. FFmpeg e FFprobe passaram em 10 cenários de conversão e bitrate, 6 do modo Original e 3 de legendas. A enumeração de encoders atesta a lista do binário, enquanto capacidade de hardware exige sondagem do adaptador. [Matriz dos motores](MOTORES.md)

## Entrega

As evidências da execução local e do CI são consolidadas após a conclusão das suítes. A homologação usa o pacote do CI e o roteiro da revisão. [Roteiro](ACCEPTANCE.md)
