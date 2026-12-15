# ADR 0014 — Acesso, logs e atualização gerenciada na P06

Estado em 14/12/2026 · implementação em validação, com gates de entrega em aberto.

## Acesso e autorização

O padrão é sem autenticação. Os modos autenticados usam exclusivamente o argumento estruturado do yt-dlp para o perfil Firefox explicitamente selecionado ou para um arquivo Netscape autorizado. A integração com o navegador usa perfis locais do Firefox no diretório padrão do usuário. A equipe avaliou Chrome e Edge e manteve esses navegadores fora das opções, pois a disponibilidade de cookies protegidos não foi comprovada pelo mecanismo suportado.

O SQLite guarda uma referência mínima protegida por DPAPI e a revisão de acesso. A autorização dos itens e a revisão são conferidas na mesma transação. Na retomada, uma divergência suspende o lote até o teste e a autorização explícita para a fonte atual. Os IDs autorizados são preservados. Uma consulta pública com fonte autenticada selecionada comprova a consulta de metadados, com estado de autenticação inconclusivo.

O modo de arquivo passa ao motor uma cópia temporária privada, pois o yt-dlp pode gravar no jar. A aplicação registra a identidade NTFS antes de escrever o conteúdo e limpa arquivos com identidade comprovada sob a exclusividade do perfil. Os registros de recuperação contêm nomes temporários gerados pelo aplicativo e identidades físicas. O arquivo original permanece sob controle do proprietário.

O prazo persistente do provedor é consultado antes de iniciar a operação de rede. Um `Retry-After` confirmado tem precedência sobre classificação de autenticação na mesma saída. Operações autenticadas de mídia passam pelo yt-dlp. A transferência HTTP direta da P05 continua reservada à consulta anônima.

## Migração e registros técnicos

A migração 13 acrescenta uma revisão de acesso aos lotes e tabelas próprias para configuração de acesso, limpeza privada, logs e atualizações. Todos os lotes preexistentes recebem a revisão anônima inicial. As migrações 1 a 12 e as atestações anteriores foram preservadas.

Os registros técnicos usam categorias tipadas. A pesquisa, visualização, cópia e exportação usam a mesma projeção. A retenção lógica é de no máximo 3.000 entradas dos últimos 30 dias, aplicada ao gravar e consultar. A exportação cria um arquivo novo em volume NTFS local, sob verificação dos ancestrais e usando o mesmo handle para criar e escrever. A limpeza opera na tabela técnica.

## Motores e aplicativo

As consultas usam os repositórios oficiais fixados do yt-dlp, Gyan FFmpeg, Deno e MediaFlow. Uma versão estável elegível precisa dos metadados do asset, incluindo tamanho e digest SHA-256. O yt-dlp exige também verificação do manifesto assinado com a chave pública fixada do projeto. O verificador local é o GnuPG já instalado pelo Git for Windows. Ausência do verificador, alteração da chave esperada ou falha de assinatura bloqueiam a ativação.

A preparação usa diretórios separados com ancestrais presos por handles NTFS. Os executáveis verificados do FFmpeg e do FFprobe são selecionados por um único registro transacional, com identidade física e SHA-256 individuais. O motor e suas dependências gerenciadas são verificados no lançamento. Um byte separado de `execution.lock` admite processos leitores concorrentes e troca exclusiva. Instalação e restauração também usam a exclusividade de despacho e o bloqueio de publicação incerta da P05-R1.

O catálogo do aplicativo consulta Releases oficiais. A atualização executável do MediaFlow exige manifesto confiável, ativação do conjunto inteiro, teste de saúde, rollback binário e comprovação de compatibilidade do esquema SQLite. Esses gates permanecem abertos. A candidata do GitHub Actions é um artefato de validação.

O plano para o atualizador do aplicativo usa pacotes completos lado a lado. A versão anterior precisa permanecer disponível enquanto a candidata é verificada em um perfil de saúde isolado. A escolha da versão ativa deve mudar somente após a validação do pacote, o fechamento seguro da instância anterior e a confirmação de saúde. A recuperação deve distinguir a preparação de uma ativação confirmada usando intenção persistente. O rollback binário exige leitura compatível do esquema em uso. Uma restauração de dados é uma operação separada, sujeita a autorização e verificação de perdas. A validação de um pacote oficial do MediaFlow está vinculada à distribuição prevista para a P08.

[Fontes do yt-dlp](https://github.com/yt-dlp/yt-dlp/blob/master/README.md) · [Distribuições Windows indicadas pelo FFmpeg](https://ffmpeg.org/download.html#build-windows) · [Deno](https://docs.deno.com/runtime/getting_started/installation/) · [GitHub Release Assets](https://docs.github.com/en/rest/releases/assets)
