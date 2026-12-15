# P08 — Distribuição e primeira configuração

**P08 BLOCKED**

O proprietário aprovou a P07 em 15/12/2026 e autorizou a P08. A D01 define GitHub Releases em `Magayver89/MediaFlow` como canal oficial futuro. O projeto mantém uma única origem para desenvolvimento, distribuição e atualizações P06. [Aceite da P07](../p07-usability-tray-notifications/OWNER-ACCEPTANCE.md) · [Auditoria D01](AUDIT.md)

## Implementação

- A primeira configuração usa a seção Configurações e aparece quando um perfil novo chega à abertura operacional com SQLite inicializado. As ações reaproveitam o diagnóstico e o gerenciador de motores. A escolha inicial de destino exige uma pasta existente em NTFS local, com espaço e escrita verificados, fora da pasta de instalação. O assistente permite adiar a configuração. Migrações e modos de recuperação conservam o fluxo existente.
- O ZIP candidato usa o esquema 15 e inclui o inventário original, o manifesto do atualizador, a DLL Release, os assets e os avisos de terceiros. O validador extraiu 18 arquivos com o parser real da aplicação e comparou tamanhos e digests. A equivalência entre formatos de manifesto foi conferida. [Dependências e avisos](../../distribution/DEPENDENCIES.md)
- O instalador Inno Setup 7.1.1 foi compilado para laboratório. Trata a instalação inicial em um perfil sem dados anteriores, com diretório novo em volume NTFS, atalho do Menu Iniciar e atalho de desktop opcional. Sua utilização como instalador padrão depende de validação em Windows limpo e da implementação das proteções de reinstalação e desinstalação.
- O protótipo P08 foi exercitado no Edge, dentro de um perfil isolado, por HTTP em loopback. Foram conferidos o percurso do instalador, a escolha de destino, as ações simuladas da configuração inicial, a distribuição e a troca de tema. As verificações do protótipo não equivalem a ensaios nativos.
- A matriz visual executa nove cenários sintéticos com as três resoluções e os três temas. A janela Flutter usa o cabeçalho homologado de Configurações e apresenta FFmpeg e FFprobe em linhas separadas para expor diagnósticos individuais. Aparência e preferências de privacidade continuam na mesma seção, abaixo da configuração inicial. Essas diferenças em relação ao SVG estão sujeitas à conferência do proprietário.

## Regressão local

Passaram 274 testes Flutter, 21 testes nativos Windows, 13 ensaios NTFS e a validação do ICO. As suítes baseadas em perfil isolado preservaram as quatro sentinelas e o perfil original. A integração gerou 252 capturas sintéticas da P06 e 144 da P07. A matriz da primeira configuração gerou nove capturas P08. Foram examinadas capturas representativas em tema claro, escuro e sistema.

A regressão de atualização cobriu as interrupções A–F e H–J e o laboratório SQLite isolado cobriu o ponto G. Foram realizados nove ensaios de interrupção de motores, dez verificações de conversão e bitrate, seis cenários do modo Original e três verificações sintéticas de legendas. Os ensaios de SRT e VTT incorporados validaram `mov_text` e a preservação dos pacotes de áudio e vídeo. Nenhum download real de mídia integrou estes testes. [Revisão independente](REVIEW.md)

Uma execução intermediária do Actions falhou na matriz de restauração P06. O teste passou a aguardar o botão habilitado antes de acioná-lo. A reexecução nativa focal passou em perfil isolado e a etapa nativa da candidata passou no Actions. A lógica de restauração permaneceu a mesma. [Execução intermediária](https://github.com/Magayver89/MediaFlow/actions/runs/49648656812)

### Pacotes compilados localmente

| Arquivo | Tamanho em bytes | SHA-256 |
|---|---:|---|
| `MediaFlow-Windows-x64.zip` | 15.341.703 | `2109b663b4f0e41b6a67f297f15adac625b196b5960abd01ace5791a785d054e` |
| `MediaFlow-Setup-1.0.0-x64.exe` | 13.669.801 | `75413a6fa557d7a0165c364c24db866e1c590861e8155340c6618c95786c0656` |

O build local usa o commit `644194145ca5ada6a693ca56e2fd55950ba283e3`. O smoke test extraiu o ZIP, confirmou a abertura e a saída normal do executável e verificou o SQLite 15, `integrity_check` e `foreign_key_check` em perfil novo isolado. As quatro sentinelas do perfil original conferiram. Um ZIP sintético com digest divergente foi rejeitado pelo validador. O instalador foi compilado e inspecionado como PE x64. A instalação e a validação em Windows limpo continuam pendentes.

### GitHub Actions

O commit `644194145ca5ada6a693ca56e2fd55950ba283e3` passou no GitHub Actions na segunda tentativa. Na primeira, a suíte nativa passou e a leitura da fixture de evolução SQLite recebeu `SQLITE_BUSY`. A matriz passou localmente, no CI anterior e na reexecução do mesmo SHA. [CI da candidata](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397) · [CI anterior](https://github.com/Magayver89/MediaFlow/actions/runs/49651233475)

Os quatro artefatos finais foram baixados e comparados com os digests do GitHub. A inspeção validou os 18 membros do ZIP, o commit dos manifestos, a versão de produto, os executáveis e DLLs PE x64, a DLL Release do Flutter e os dois manifestos internos. As nove capturas passaram pelas verificações de dimensões, CRC, SHA-256 e OCR. A análise do log final não encontrou correspondências nos padrões de credenciais pesquisados. [Manifesto](SHA256.json)

| Arquivo no CI | Tamanho em bytes | SHA-256 |
|---|---:|---|
| `MediaFlow-Windows-x64.zip` | 15.343.818 | `8c8cc1344f9b2120b873537a10c8dbf0a65c3d09fdb5d13098930698f494219d` |
| `MediaFlow-Setup-1.0.0-x64.exe` | 13.671.451 | `b0535faafc48b07e99c132aa817d93a6b0046df9da2b48712bfd1e876bb7e7ad` |

[ZIP Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16936393343) · [Instalador de laboratório](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16935303380) · [Capturas P08](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16936737973) · [Evidências de distribuição](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16935762504)

## Pendências de aceite

- Integrar a reinstalação e a desinstalação à exclusividade do perfil, à verificação de publicações incertas e à identidade dos componentes no disco.
- Executar instalação, execução do ZIP, coexistência, atualização pelo atalho, primeiro rollback e desinstalação em instalações limpas de Windows 10 e 11 x64.
- Verificar o provisionamento do runtime C++ e do verificador confiável do yt-dlp nesse laboratório. Confirmar a matriz visual da primeira configuração com dados sintéticos.
- Concluir as decisões sobre assinatura de código, marca e licença. A publicação oficial exige homologação e nova autorização do proprietário.

[Roteiro de homologação](ACCEPTANCE.md)
