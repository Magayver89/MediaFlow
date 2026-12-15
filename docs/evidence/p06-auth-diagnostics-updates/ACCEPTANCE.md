# P06 — Roteiro de homologação

**P06 BLOCKED**. O proprietário homologou a P05-R1. A P06 continua em validação e requer confirmação formal própria. Execute este roteiro em um perfil separado, com fontes sintéticas ou conteúdo próprio autorizado para o teste.

## Acesso e diagnóstico

1. Abra Configurações com um perfil novo. Confira os três modos, a configuração inicial sem autenticação e a indicação de perfis indisponíveis.
2. Selecione um perfil Firefox autorizado e confirme a operação. Teste um link de vídeo próprio ou autorizado. Confira o resultado de metadados e o estado inconclusivo quando o acesso poderia ser público.
3. Selecione um arquivo Netscape local autorizado. Confira que a interface mantém o conteúdo privado, que o arquivo original conserva o mesmo SHA-256 e que uma fonte substituída exige validação novamente.
4. Autorize um lote e solicite pausa. Altere a fonte. Confirme que a retomada exige novo teste e autorização para o mesmo conjunto. Desconecte e confirme a volta ao modo anônimo com a origem intacta.
5. Use fixtures para sessão expirada, CAPTCHA, acesso recusado, HTTP 429 individual e limitação global com `Retry-After`. Confira que os novos pedidos são suspensos durante o prazo do provedor.
6. Execute o diagnóstico local. Confira versão, arquitetura, SQLite, motores, gravação, espaço, fila, concorrência, encoder, acesso e publicação incerta. Abra a página de logs, aplique nível, componente e busca, copie, exporte para arquivo novo e limpe com confirmação. Compare o texto exibido, copiado e exportado. Confira o histórico e as atestações após a limpeza.

## Atualização e recuperação

7. Consulte versões dos quatro componentes. Confira a origem, a versão e o hash informado para a versão candidata. A consulta deve funcionar sem iniciar instalação.
8. Use um ambiente isolado para verificar candidato legítimo e recusar digest, arquitetura, assinatura, versão e ZIP inválidos. Verifique o executável e sua dependência antes de iniciar. Para FFmpeg, confirme FFprobe da mesma versão e exercite MP4, MP3, remux, Original e legenda.
9. Com uma fila ativa, outra instância ou publicação incerta, tente ativar ou restaurar. Verifique que a troca é recusada e a fila ou a publicação são preservadas. Interrompa uma preparação e compare a seleção ativa e a seleção anterior após reiniciar.
10. Quando o atualizador do aplicativo estiver disponível para fixtures, exercite a troca do conjunto completo, fechamento, verificação de saúde, confirmação, restauração após falha e compatibilidade com a migração 13. Confira a mensagem de ausência quando não houver release verificável.

## Interface e entrega

11. Compare Configurações em 1024 × 768, 1280 × 720 e 1920 × 1080 com os [SVGs e o protótipo](../../design/p06/README.md). Confira claro, escuro, sistema, texto ampliado, teclado e foco. Revise os estados de acesso, logs, atualização, rollback e bloqueio.
12. Abra Início e Downloads. Confira navegação, percentuais da fila, retomada, legendas e sincronização da biblioteca com a base homologada.
13. Confira no pacote hospedado o SHA do commit compilado, o manifesto interno, o PE x64, o SHA-256 do ZIP e os hashes e tamanhos dos arquivos. Inspecione apenas as capturas sintéticas do artefato específico.

As evidências automatizadas e os gates que ainda exigem validação estão no [relatório técnico](REPORT.md).
