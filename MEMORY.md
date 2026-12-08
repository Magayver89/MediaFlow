# Memória do projeto

## 06/12/2026 — baseline
- Nome MediaFlow e conceito visual índigo/ciano aprovados; versão planejada 1.0.0.
- Flutter Desktop/Dart Windows x64 escolhido em vez de Delphi; SQLite para fila/histórico e ID YouTube.
- Downloads individuais e playlists com seleção; criar subpasta pelo título da playlist; não numerar nem adicionar ID ao arquivo. Título original + extensão, sujeito às restrições Windows.
- MP4, original/alta/média/baixa (máximo disponível/1080/720/480); MP3 com taxas selecionáveis. Conversão local após download; metadados/capa quando disponíveis.
- Aprovadas as sugestões finais de clipboard, múltiplos links, qualidade individual, filas configuráveis, recuperação, preservação da origem, conflitos sem sobrescrita, reutilização, notificações, bandeja, instalador/portátil e gratuidade sem anúncios.
- Legendas opcionais, oficiais/automáticas, idiomas, SRT/VTT, separadas/incorporadas; desativadas inicialmente.
- Log do Stacher mostrou sessão inválida, verificação de robô e retries repetidos; evitar misturar modos de cookies, classificar falha e pausar. Não há confirmação de que o motor de conversão chegou a executar.
- Repositório privado Magayver89/MediaFlow, branch main. Acesso de escrita confirmado.
- Propostas técnicas iniciais: Riverpod, Inno Setup, esquema SQLite e detalhes de arquitetura. Validar SDK, dependências, licenças e compatibilidade; decisões podem ser revisadas sem modificar escopo.
- Nenhum código Flutter ou teste executado nesta etapa. Marca comercial e acesso real ao YouTube não validados.

## 07/12/2026 — P01

- Windows 11 x64 com Flutter 3.44.0 estável e Dart 3.12.0. As versões diretas e a resolução foram fixadas no `pubspec.yaml` e no `pubspec.lock`. O runner usa a versão interna 0.1.0+1 para o bootstrap.
- Aparência persistida em um arquivo local por usuário, atrás de uma interface de domínio. O aplicativo guarda apenas o modo de tema. A avaliação do adaptador `SharedPreferencesAsync` para Windows identificou perda do sinal de falha ao gravar e uma dependência transitiva que exigia links simbólicos. A solução final com Dart IO elimina ambos no bootstrap. [Decisão técnica](docs/decisions/0001-bootstrap-flutter-windows.md).
- O ICO é produzido a partir do SVG aprovado com o rasterizador Flutter, incorporado pelo runner como recurso e mantido fora do Git. O arquivo gerado localmente foi verificado como ICO de nove resoluções.
- O Visual Studio com a carga de trabalho de C++ está ausente. O build release e a integração nativa foram tentados e ficaram bloqueados antes da compilação. O workflow foi configurado e segue sem execução confirmada. [Evidências](docs/evidence/p01-bootstrap/README.md).
- P01 implementada e aguardando validação nativa e aceite. A P02 permanece aguardando revisão e aprovação da P01.
