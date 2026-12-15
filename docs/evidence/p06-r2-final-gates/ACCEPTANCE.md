# Roteiro de homologação P06-R2

Usar perfil isolado e pacotes de teste na homologação do atualizador. A aprovação da P06 depende da confirmação formal do proprietário.

| Área | Verificação |
| --- | --- |
| Firefox | Autorizar um perfil de teste, consultar e confirmar que alterações internas legítimas mantêm o acesso. Substituir ou remover a pasta e verificar que a fila fica preservada. Reautorizar e retomar explicitamente. |
| Miniaturas | Conferir catálogo com URLs permitidas e registros legados inválidos. A miniatura inválida ou redirecionada deve usar o placeholder sem afetar o restante do cartão. |
| Atualização | Instalar o pacote inteiro em perfil isolado. Conferir que a candidata só assume a seleção após comprovar a abertura. Interromper a preparação, a abertura e o rollback e verificar banco e pacotes preservados. |
| Evolução SQLite | Ativar o conjunto sintético v15 por meio do atualizador do aplicativo sobre um perfil v14 preenchido. Conferir backup com WAL, seleção atômica, banco original preservado, abertura delegada e recusa de rollback incompatível com dados posteriores. Repetir com falha e interrupção durante a migração. |
| Motores | Conferir restauração manual e rollback gerenciado separadamente. Verificar pacote recusado, falta de dependência, origem indistinta ou alterada e bloqueios globais. Manter FFmpeg/FFprobe como conjunto. |
| Logs e exportação | Conferir consulta, cópia e exportação sanitizadas. A limpeza dos registros deve preservar autorizações, reservas, atestações e publicações em reconciliação. |
| Interface | Conferir acesso, diagnóstico, logs, atualização e recuperação em 1024 × 768, 1280 × 720 e 1920 × 1080, nos temas claro, escuro e sistema. Comparar Início, Downloads e Configurações com as referências homologadas. |
| Artefatos | Conferir o SHA do commit compilado, os hashes, os tamanhos, a arquitetura PE x64 e as imagens sintéticas do CI correspondente à R2. |

## Cobertura a completar

| Gate | Evidência disponível | Verificação pendente |
| --- | --- | --- |
| Interface | Capturas de acesso nas três resoluções e nos três temas. Capturas de diagnóstico, exportação, atualizações, Início e Downloads em cenários sintéticos. | Completar a matriz de atualização do aplicativo, falha de saúde, confirmação, rollback, restauração manual, recuperação pendente, esquema incompatível e bloqueios por fila ativa, outra janela e publicação incerta. Repetir as combinações restantes de resolução e tema. |
| Motores | Instalação dos três grupos oficiais, sondagens locais, recusa de assinatura adulterada do yt-dlp e restauração isolada. Testes de SQLite/NTFS com pacotes sintéticos. | Completar a matriz por grupo, em especial interrupção durante staging e ativação, dependência substituída e bloqueios de atualização com publicação incerta ou outra instância. |
| Homologação | Roteiro e evidências automatizadas disponíveis. | Obter confirmação formal do proprietário após o fechamento dos gates anteriores. |

[Relatório](REPORT.md) · [Matriz de interrupção](MATRIX.md)
