# ADR 0009 — Seleção e validação de encoder H.264

O serviço consulta `Win32_VideoController` via PowerShell do Windows com comando fixo e sem perfil. Usa a enumeração D3D11 do próprio FFmpeg para vincular Quick Sync e AMF a adaptadores compatíveis. Quando há vários adaptadores NVIDIA, usa os índices que o NVENC reporta. O modelo, o driver e a classificação conhecida ajudam o usuário a reconhecer cada GPU. Seleções com identidade ambígua ou sonda malsucedida não são usadas como prova de suporte. [Inventário de controladores de vídeo](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-videocontroller) · [Dispositivos de aceleração do FFmpeg](https://ffmpeg.org/ffmpeg.html#Advanced-Video-options)

O remux preferencial mantém vídeo H.264 compatível e copia AAC quando possível. Em recodificação, uma sonda curta usa o encoder, ajuste, resolução e adaptador pretendidos. Ela exige MP4 H.264 4:2:0 validado pelo FFprobe. Entre candidatos elegíveis, o modo Automático prioriza o menor tempo da sonda. O resultado pode ser reutilizado durante a seleção sequencial por até dez minutos se executáveis, perfil e dimensões continuarem equivalentes. A entrada de teste é sintética.

| Perfil | CPU | NVENC | Quick Sync | AMF |
| --- | --- | --- | --- | --- |
| Rápido | veryfast, CRF 21 | p2, VBR CQ 27 | veryfast, qualidade global 27 | speed, CQP 27/27/29 |
| Equilibrado | fast, CRF 20 | p4, VBR CQ 23 | medium, qualidade global 23 | balanced, CQP 23/23/25 |
| Qualidade máxima | medium, CRF 18 | p6, VBR CQ 19 | slow, qualidade global 19 | quality, CQP 19/19/21 |

Esses parâmetros representam modos diferentes de controle de qualidade. As sondas testam o conjunto completo de opções do FFmpeg local. O nome do perfil não implica equivalência objetiva ou visual entre motores. O MP3 usa libmp3lame em CPU.

O FFmpeg consome arquivos verificados. Cada troca de encoder usa um caminho novo em staging. Um erro de inicialização ou de codificação por hardware reconhecido pode tentar outro candidato. A CPU só é usada como fallback quando habilitada. Falhas de armazenamento, permissões, entrada inválida, integridade e cancelamento encerram a tentativa. O FFprobe e os checks de identidade e SHA-256 continuam requisitos da publicação.

O relógio de codificação mede avanços de `out_time_us`. Cinco minutos sem avanço encerram o subprocesso. O teto do host é 24 horas. FPS, velocidade e ETA vêm da saída estruturada. O produto usa decodificação em CPU com o modo de entrada aceito pelo encoder. O ensaio D3D11VA desta máquina demonstrou compatibilidade desigual entre VP9 e AV1. [Relatório de desempenho](../evidence/p04-r2-performance/REPORT.md)

A migração 6 cria armazenamento para preferências e para o histórico de encoders. Congelar a configuração na aquisição evita que alterações durante uma conversão mudem as opções de fallback. Os arquivos e as garantias de publicação da P04-R1 permanecem sujeitos ao mesmo protocolo.
