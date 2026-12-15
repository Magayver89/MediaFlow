# Roteiro de homologação — P06-R1

**P06-R1 BLOCKED.** Cenários manuais aguardam confirmação do proprietário após o fechamento dos gates locais, CI e artefatos da revisão.

| Área | Cenário e resultado esperado |
| --- | --- |
| Autenticação | Conferir modo anônimo, fonte de arquivo autorizada, Firefox suportado, fonte ausente, teste positivo e negativo e desconexão. Usar somente conteúdo expressamente autorizado. Desconectar mantém o arquivo e a sessão de origem. |
| Diagnóstico e logs | Exportar o diagnóstico e os logs com dados sintéticos. Pesquisar, filtrar, copiar e limpar. Confirmar UTF-8, inclusão de eventos da fila, ausência dos marcadores privados e preservação das provas de publicação. |
| Motores | Validar procedência, hash, assinatura quando aplicável e sondagem funcional. Confirmar o rollback gerenciado e a restauração manual separadamente. Recusar caminho desaparecido, arquivo trocado, pacote incompatível, fila ativa e publicação incerta. |
| Atualização do aplicativo | Em perfil isolado, validar versão disponível, pacote integral, recusa de manifesto ou hash divergente, cancelamento, confirmação de saúde e abertura real. Verificar guarda de outra janela, fila ativa, legenda em publicação e publicação incerta. |
| Rollback | Reverter a primeira instalação gerenciada para o conjunto original e reverter entre dois conjuntos gerenciados. Conferir estado, histórico e banco após fechar as janelas. Forçar falha de saúde e comprovante antigo. Confirmar que esquema divergente impede a seleção e preserva banco e conjuntos. |
| Interrupções | Encerrar em cada ponto aplicável A–J e reabrir. Conferir diário, versão ativa, versão anterior, banco e identidades. Em cenário ambíguo, verificar preservação e estado de recuperação. Simular esquema incompatível no ponto G e confirmar o bloqueio antes de gravar no banco principal. |
| Visual | Comparar 1024 × 768, 1280 × 720 e 1920 × 1080 em claro, escuro e sistema. Conferir todos os estados de acesso, diagnóstico, logs e atualização, incluindo progresso, falha, rollback, restauração manual, fila ativa e publicação incerta. Comparar Início e Downloads com a P05-R1. |
| Distribuição | Conferir os ZIPs do CI Windows da revisão, o commit compilado, o manifesto, os hashes, os tamanhos, os executáveis PE x64 e as dimensões das capturas sanitizadas. |

O laboratório já cobre a gravação interrompida do ponto B com bytes sintéticos, abertura nativa, rollback e rejeição de comprovante antigo. Aguardar a conclusão das verificações de interrupção antes de usar este roteiro como critério de aceite da candidata.

[Referência visual aprovada para implementação](../../design/p06/README.md) · [Relatório técnico](REPORT.md)
