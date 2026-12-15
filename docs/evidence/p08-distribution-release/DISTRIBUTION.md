# Distribuição P08-D01

O mesmo repositório atende desenvolvimento e distribuição. O atualizador P06 conserva o repositório, o nome `MediaFlow-Windows-x64.zip` e as verificações de origem e integridade existentes. A auditoria encontrou o repositório já público. [Auditoria](AUDIT.md)

| Artefato do Actions | Finalidade |
|---|---|
| [MediaFlow-Windows-x64-P08](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16936393343) | ZIP 1.0.0 candidato, manifestos, checksums, avisos e notas. |
| [MediaFlow-Installer-P08](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16935303380) | Setup 1.0.0 x64 para instalação inicial de laboratório, com o checksum da compilação. |
| [MediaFlow-Capturas-P08](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16936737973) | Nove capturas de widgets sintéticos com manifesto próprio. |
| [MediaFlow-Distribution-Evidence-P08](https://github.com/Magayver89/MediaFlow/actions/runs/49652454397/artifacts/16935762504) | Resultado do parser do atualizador, metadados da candidata e manifestos compilados. |

Os artefatos do Actions são destinados à validação. A publicação no canal oficial ocorrerá após homologação formal da P08 e autorização específica. [Uso da candidata](../../distribution/USO.md) · [Aceite](ACCEPTANCE.md)

Para conferir todas as entradas de `SHA256SUMS.txt` de uma vez, reúna em uma pasta os arquivos dos artefatos do ZIP e do instalador. Eles compartilham o checksum da mesma compilação. [Manifesto de evidências](SHA256.json)

Os hashes dos documentos no manifesto de evidências correspondem aos bytes das versões armazenadas no Git. Em um checkout Windows, a conversão de quebras de linha pode alterar os bytes dos arquivos de texto locais.
