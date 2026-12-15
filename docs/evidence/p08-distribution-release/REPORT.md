# P08 — Distribuição e primeira configuração

**P08 BLOCKED**

O proprietário aprovou a P07 em 15/12/2026 e autorizou a P08. A D01 define GitHub Releases em `Magayver89/MediaFlow` como canal oficial futuro. O projeto mantém uma única origem para desenvolvimento, distribuição e atualizações P06. [Aceite da P07](../p07-usability-tray-notifications/OWNER-ACCEPTANCE.md) · [Auditoria D01](AUDIT.md)

## Implementação

- A primeira configuração usa a seção Configurações e aparece quando um perfil novo chega à abertura operacional com SQLite inicializado. As ações reaproveitam o diagnóstico e o gerenciador de motores. A escolha inicial de destino exige uma pasta existente em NTFS local, com espaço e escrita verificados, fora da pasta de instalação. O assistente permite adiar a configuração. Migrações e modos de recuperação conservam o fluxo existente.
- O ZIP candidato usa o esquema 15 e inclui o inventário original, o manifesto do atualizador, a DLL Release, os assets e os avisos de terceiros. O validador extraiu 18 arquivos com o parser real da aplicação e comparou tamanhos e digests. A equivalência entre formatos de manifesto foi conferida. [Dependências e avisos](../../distribution/DEPENDENCIES.md)
- O instalador Inno Setup 7.1.1 foi compilado para laboratório. Trata a instalação inicial em um perfil sem dados anteriores, com diretório novo em volume NTFS, atalho do Menu Iniciar e atalho de desktop opcional. Sua utilização como instalador padrão depende de validação em Windows limpo e da implementação das proteções de reinstalação e desinstalação.
- O protótipo P08 foi exercitado no Edge, dentro de um perfil isolado, por HTTP em loopback. Foram conferidos o percurso do instalador, a escolha de destino, as ações simuladas da configuração inicial, a distribuição e a troca de tema. As verificações do protótipo não equivalem a ensaios nativos.
- A matriz visual executa nove cenários sintéticos com as três resoluções e os três temas. A janela Flutter usa o cabeçalho homologado de Configurações e apresenta FFmpeg e FFprobe em linhas separadas para expor diagnósticos individuais. Aparência e preferências de privacidade continuam na mesma seção, abaixo da configuração inicial. Essas diferenças em relação ao SVG estão sujeitas à conferência do proprietário.

## Regressão local inicial

Passaram 265 testes Flutter, 13 ensaios NTFS e a validação do ICO. As três suítes preservaram as quatro sentinelas e o perfil original. Esses resultados não abrangem a instalação em máquina limpa.

## Pendências de aceite

- Integrar a reinstalação e a desinstalação à exclusividade do perfil, à verificação de publicações incertas e à identidade dos componentes no disco.
- Executar instalação, execução do ZIP, coexistência, atualização pelo atalho, primeiro rollback e desinstalação em instalações limpas de Windows 10 e 11 x64.
- Verificar o provisionamento do runtime C++ e do verificador confiável do yt-dlp nesse laboratório. Confirmar a matriz visual da primeira configuração com dados sintéticos.
- Concluir as decisões sobre assinatura de código, marca e licença. A publicação oficial exige homologação e nova autorização do proprietário.

[Roteiro de homologação](ACCEPTANCE.md)
