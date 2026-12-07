# Plano de testes
Estado inicial: NOT RUN para todos os testes. Este arquivo define critérios, não resultados.

| ID | Cenário e resultado esperado |
|---|---|
| T01 | Link individual, playlist, misto e inválido; escolha correta, sem download prévio. |
| T02 | Playlist extensa com itens indisponíveis; seleção, filtro, inversão, somente novos e opções por item preservadas. |
| T03 | Playlist cria pasta pelo título e mídia usa título + extensão sem números/IDs; Unicode preservado. |
| T04 | Títulos reservados, caracteres inválidos, caminhos longos e traversal; saída contida no destino ou erro claro. |
| T05 | Mesmo ID/perfil/destino válido é ignorado; arquivo ausente permite nova tentativa; título alterado reconhecido. |
| T06 | Mesmo ID em MP3/MP4 ou qualidades distintas; conflito exige escolha; títulos iguais de IDs diferentes não sobrescrevem. |
| T07 | Outra playlist reutiliza arquivo compatível se autorizado; playlists homônimas não se misturam silenciosamente. |
| T08 | Duas tarefas concorrentes iguais não publicam duplicatas; crash entre arquivo e DB é reconciliado. |
| T09 | MP4 original e limites 1080/720/480; sem upscale; validar streams e resolução real; remux quando compatível. |
| T10 | MP3 320/192/128/personalizado com faixa de áudio; validar codec; metadados/capa opcionais. |
| T11 | Legendas off por padrão; oficial preferida; automática opcional; SRT/VTT, idiomas, separada/incorporada/ambas. |
| T12 | Legenda ausente/falha não impede mídia; baixar posteriormente sem baixar mídia novamente; MP3 só separada. |
| T13 | Conversão/FFprobe falha, disco cheio ou acesso negado: não concluir, não apagar origem, não publicar corrompido. |
| T14 | Fila 1–5 downloads e conversão independente; cancelar, pausar, repetir, fechar/reabrir, retomar quando possível. |
| T15 | Erro de sessão, verificação de robô e HTTP 429 pausam fila; não há loop de retry nem evasão. |
| T16 | Autenticação sem cookies por padrão; modos exclusivos; autorização explícita; dados de sessão ausentes de DB e logs. |
| T17 | Falha transitória respeita limite de tentativas; erro isolado não bloqueia outros. |
| T18 | Processo com saída UTF-8, stderr intenso, espaços, caracteres de shell e cancelamento de filhos; sem execução arbitrária. |
| T19 | Atualização oficial válida, inválida, interrompida e rollback; não atualizar durante execução. |
| T20 | Clipboard opt-in, múltiplos links, bandeja e notificação; sem exposição de dados. |
| T21 | Temas claro/escuro/sistema, navegação teclado, redimensionamento, mensagens pt-BR. |
| T22 | Instalação limpa, atualização e portátil Windows x64; dependências, ícone, desinstalação sem apagar mídia sem autorização. |

## Estratégia
Unitários com filesystem temporário, SQLite e subprocessos simulados; fixtures JSON sem dados pessoais; integração com mídia própria local e motores reais; homologação com conteúdo autorizado e ambiente Windows. Separar falhas externas do resultado de testes determinísticos. Registrar comando, versão, resultado e evidência sanitizada. Critério final: todos os testes críticos aprovados e limitações explícitas.
