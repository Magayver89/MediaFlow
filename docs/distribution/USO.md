# MediaFlow no Windows x64

O MediaFlow é gratuito, sem anúncios ou assinaturas. Use mídias próprias ou autorizadas. A distribuição oficial ocorrerá no [GitHub Releases do MediaFlow](https://github.com/Magayver89/MediaFlow/releases) após homologação. A candidata P08 está em validação para Windows 10 e Windows 11 x64.

## Abrir a candidata em laboratório

1. Use um Windows x64 de teste e instale o [Microsoft Visual C++ Redistributable x64](https://learn.microsoft.com/pt-br/cpp/windows/latest-supported-vc-redist) se necessário.
2. Confira os hashes em `SHA256SUMS.txt`. A candidata ainda não tem assinatura de código, e o Windows pode apresentar um aviso de reputação. Preserve as proteções do sistema.
3. Extraia todo o ZIP para uma pasta NTFS local e execute `MediaFlow.exe`. O ZIP usa o perfil Windows do MediaFlow. Extraí-lo em outra pasta mantém o mesmo banco, fila e biblioteca para aquele usuário.
4. Para ensaiar a instalação inicial, use o setup somente em perfil descartável, sem instalações ou dados anteriores do MediaFlow. O atalho do Menu Iniciar acompanha essa instalação inicial. O atalho de desktop é opcional. A desinstalação e a reinstalação continuam em validação.

## Configuração e uso

- **Configurações.** Na primeira abertura, escolha uma pasta de destino existente em NTFS local e configure os motores. Para usar executáveis que você já tem, selecione-os no diagnóstico. Em **Atualizações seguras**, você pode obter motores verificados. A aquisição gerenciada do yt-dlp depende de um verificador de assinatura confiável disponível para o MediaFlow. É possível adiar tudo e voltar a Configurações mais tarde.
- **Início.** Cole um ou vários links e revise os vídeos e playlists. Defina MP4, MP3 ou Original, qualidade e preferências de legenda. O modo Original preserva os bytes quando há um arquivo único e usa unificação sem recodificação quando as origens exigem unificação compatível. A autorização da fila exige ação explícita.
- **Fila.** Ajuste limites independentes de downloads e conversões na área de desempenho. **Pausar** bloqueia novos despachos até um estado seguro. **Parar** encerra o trabalho ativo e mantém itens recuperáveis. **Continuar fila** exige ação explícita, inclusive depois de reabrir o aplicativo. Em caso de bloqueio global, confira o motivo exibido antes de continuar.
- **Downloads.** Use a biblioteca para pesquisar, verificar e abrir arquivos publicados. As opções de legenda e reprocessamento reutilizam os artefatos existentes quando sua integridade pode ser comprovada.
- **Preferências do Windows.** Clipboard, bandeja e notificações são opt-in. A detecção de link só oferece uma ação, e a janela minimizada para a bandeja pode continuar processando a fila. Use **Sair do MediaFlow** e aguarde o encerramento antes de manutenção.
- **Diagnóstico.** Confira SQLite, caminhos, motores, espaço e gravação em **Configurações → Diagnóstico do sistema**. A exportação sanitizada reúne os resultados técnicos pertinentes. Mantenha o perfil e as mídias separados da pasta dos binários. Preserve o perfil ao experimentar outra cópia da candidata.

[Notas da candidata](RELEASE-NOTES.md) · [Dependências e licenças](DEPENDENCIES.md) · [Roteiro de homologação](../evidence/p08-distribution-release/ACCEPTANCE.md)
