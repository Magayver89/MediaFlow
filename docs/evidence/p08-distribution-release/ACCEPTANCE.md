# Roteiro de homologação P08

A P08 aguarda validação em Windows 10 e Windows 11 x64 limpos. A P07 permanece homologada. O instalador atual é uma candidata de laboratório para instalação inicial. Execute-o somente em perfil descartável sem MediaFlow anterior.

| Cenário | Critério de aceite |
|---|---|
| Pacotes | Comparar `SHA256SUMS.txt`, origem do CI, PE x64, versão, inventário interno e ícone. Conferir presença do ZIP, setup, notas, avisos e manifestos. |
| Máquina limpa | Usar ambientes sem SDK, Git, Flutter ou motores. Conferir runtime x64 oficial e mensagem de bloqueio da instalação gerenciada do yt-dlp quando o verificador estiver ausente. |
| Instalação inicial | Verificar destino local NTFS, instalação por usuário, atalhos e abertura opcional. Ensaiar cancelamento e conflitos sem tocar em outro perfil. |
| Primeira abertura | Comparar temas claro, escuro e sistema a 1024 × 768, 1280 × 720 e 1920 × 1080. Conferir tabulação, diagnóstico explícito, seleção de destino, adiamento, conclusão e ausência do assistente num perfil existente. |
| Motores | Confirmar seleção manual, instalação gerenciada por consentimento e origem/versões verificadas. Ensaiar falha de integridade e preservar a configuração anterior. |
| ZIP e coexistência | Extrair para pasta NTFS distinta, iniciar pelo executável, verificar a raiz de perfil compartilhada e a exclusividade da execução. |
| Atualização e rollback | Com fixture compatível, preservar a instalação original, verificar saúde, reabrir pelo atalho e voltar ao conjunto anterior com dados preservados. |
| Reinstalação e desinstalação | Após integrar as travas, ensaiar fila ativa, bandeja, publicação incerta e outra instância. Remover somente arquivos identificados. Conferir mídia, perfil, motores e histórico após reinstalação. |
| Publicação futura | Homologar a P08, decidir assinatura, marca e licença e autorizar separadamente a publicação oficial. |
