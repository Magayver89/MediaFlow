# Backlog inicial
**P01-R1 APPROVED — READY FOR P02.** A autorização para a P02 foi recebida.

- [x] P01-T01 Criar projeto Flutter mediaflow, Windows x64, nome MediaFlow.exe; fixar SDK/dependências e CI.
  - Builds Debug e Release homologados. O workflow publicou o pacote Release com manifesto SHA-256.
- [x] P01-T02 Material 3, identidade SVG, temas, navegação pt-BR, configurações e acessibilidade.
  - Identidade aprovada e homologação manual 9/9 PASS. Os nove quadros do ícone incorporado foram conferidos no executável.

Consulte o [aceite da P01-R1](docs/evidence/p01-r1-native-validation/ACCEPTANCE.md).

- [x] P02-T01 SQLite, migrações, índices e repositórios; persistência e recuperação.
- [x] P02-T02 ProcessRunner Windows, stdout/stderr, UTF-8, timeout, cancelamento, mocks.
- [x] P02-T03 Descoberta e diagnóstico de motores, espaço e permissões.
- [x] P02-R01 Inicializar SQLite ao abrir o aplicativo e separar a recuperação da fila.
- [x] P02-R02 Verificar o encerramento da árvore de processos por timeout em execuções repetidas.

**P02-R1 APPROVED — READY FOR P03.** O proprietário confirmou 11/11 cenários manuais e autorizou a P03. [Registro do aceite](docs/evidence/p03-metadata-and-playlists/REPORT.md#aceite-da-p02-r1)

- [x] P03-T01 Validar links, consulta individual/playlist, escolha em link misto.
  - Consultar playlists grandes com leitura incremental de JSON, limites de memória e tratamento explícito de respostas incompletas ou truncadas.
  - Preservar metadados existentes quando a consulta simplificada omitir campos. Tratar vídeos indisponíveis e itens sem ID acessível.
- [x] P03-T02 Lista pesquisável, seleção, somente novos, opções globais/individuais.
- [x] P03-T03 Sanitizar títulos e caminhos, planejar pastas e tratar conflitos. A criação da pasta ocorre na execução do pipeline.
  - Identificar aliases físicos e colisões de caminhos Windows. Manter os títulos originais, sem numeração ou ID no nome dos arquivos.
- [x] P03-T04 Duplicidade por ID/perfil/destino, existência/validade, concorrência e planejamento de reaproveitamento.

**P03 READY FOR REVIEW.** A P04 aguarda revisão e aprovação formal da P03. [Relatório da P03](docs/evidence/p03-metadata-and-playlists/REPORT.md)

- [ ] P04-T01 Download vídeo original/1080/720/480 e faixa de áudio.
- [ ] P04-T02 Conversão MP4/MP3, remux, FFprobe, publicação segura, metadados/capa.
- [ ] P05-T01 Legendas oficiais/automáticas, idioma, SRT/VTT, faixa MP4, download posterior.
  - Persistir legendas independentemente da existência de MP4 ou MP3.
- [ ] P05-T02 Fila, limites configuráveis, progresso, pausa/cancelamento/retomada/retry.
  - Assumir propriedade exclusiva da fila antes da recuperação e reconciliar os registros do banco com os arquivos físicos.
  - Aplicar alterações de esquema por migrações adicionais versionadas, preservando os dados e a migração inicial.
- [ ] P05-T03 Histórico, abrir arquivo/pasta, recuperação após fechamento.
- [ ] P06-T01 Modos de autenticação exclusivos e teste explícito; nenhum segredo em logs/DB.
- [ ] P06-T02 Classificar falhas e pausas globais, retry transitório, logs exportáveis.
- [ ] P06-T03 Atualizador de motores e app com integridade, teste e rollback.
- [ ] P07-T01 Clipboard opt-in e múltiplos links; bandeja, notificações.
- [ ] P07-T02 Polimento visual, teclado, contraste e resolução de telas.
- [ ] P08-T01 Testes determinísticos e Windows real conforme TESTS.md.
- [ ] P08-T02 Instalador/portátil, ícone ICO gerado do SVG, licenças e revisão de marca.
- [ ] P08-T03 Aceite, changelog e release 1.0.0.
