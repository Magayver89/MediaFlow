# 0004 — Descoberta de motores e diagnóstico do ambiente

O MediaFlow busca cada motor pelo caminho selecionado no diálogo nativo ou pelo nome esperado em uma pasta que o usuário marcou como confiável. Caminhos explícitos têm precedência. A descoberta de pasta resolve links antes de verificar a contenção. A inspeção exige um executável local PE x64 e exige que o comando de versão responda com o formato correspondente ao motor. Um comando com timeout e estados individuais conserva a utilidade do diagnóstico quando apenas parte dos componentes está instalada.

A interface exibe somente versões com formato reconhecido e códigos de status traduzidos. A sondagem do destino obtém bytes livres para o usuário via `GetDiskFreeSpaceExW` e comprova a escrita com um arquivo descartável em diretório exclusivo, removido ao final. O usuário pode repetir as sondagens em Configurações. A instalação e a atualização seguem planejadas para a P06. [GetDiskFreeSpaceExW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getdiskfreespaceexw)

## Fontes e licenças

| Motor | Fonte da validação | Licença |
|---|---|---|
| yt-dlp | [Releases oficiais](https://github.com/yt-dlp/yt-dlp/releases) | Código Unlicense. O executável PyInstaller usado nesta fase é GPLv3+. [Licenciamento](https://github.com/yt-dlp/yt-dlp#licensing) |
| FFmpeg e FFprobe | [Distribuições Windows indicadas pelo FFmpeg](https://ffmpeg.org/download.html#build-windows), com o [build Gyan 9.1 Essentials](https://github.com/GyanD/codexffmpeg/releases/tag/9.1) | O build testado inclui GPL v3 e usa `--enable-gpl` e `--enable-version3`. [Licenciamento](https://ffmpeg.org/legal.html) |
| Deno | [Releases oficiais](https://github.com/denoland/deno/releases) | MIT para o projeto. [Licença](https://github.com/denoland/deno/blob/main/LICENSE.md) |

Os arquivos de teste foram comparados com os digests SHA-256 dos releases de origem. Os motores são configurados pelo usuário e ficam fora do pacote do MediaFlow. Antes de empacotar algum motor em uma fase posterior, revisar as condições da compilação escolhida e de suas dependências. [Evidências da P02](../evidence/p02-infrastructure/REPORT.md)
