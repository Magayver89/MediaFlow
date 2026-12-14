# Homologação da P05-R1

**P05-R1 READY FOR ACCEPTANCE. Aceite formal pendente.** Use a candidata do commit `035e807c8fc0dc87665b590c94f20bb28e65e58c` com mídia autorizada em destino e banco isolados. O volume e os arquivos da reprodução controlada são temporários. [Candidata](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642/artifacts/16761545171) · [Capturas](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642/artifacts/16758894464)

1. Abra a candidata e confira que os controles de concorrência, pausa, parada, progresso por playlist e legendas mantêm o comportamento da P05.
2. Com a fixture de confirmação interrompida no lote A, tente despachar outro lote, o próprio lote e um vídeo individual. Confira a mensagem de publicação pendente e a preservação das autorizações.
3. Na mesma condição, tente reprocessar uma origem verificada, consultar legendas, publicar uma legenda separada e incorporar uma faixa. Confirme que a operação é suspensa antes de iniciar os motores de transferência.
4. Confira que a recuperação preserva um destino de identidade desconhecida e uma tentativa sem lote com provas insuficientes. Com provas completas e válidas, confirme a reconciliação, o estado aguardando na abertura e a retomada após ação explícita.
5. Mantenha outra instância com uma tarefa ativa e confirme que a instância secundária não disputa a trava nem altera os arquivos. Confira a abertura segura da biblioteca e os casos do modo Original.
6. Compare as seis capturas sanitizadas com a interface da candidata. Confira o cabeçalho a 40%, a fila pausada e parada, o tema claro e os painéis de concorrência e legenda.

Registre versão, resultado por cenário e divergências. A P06 permanece bloqueada até homologação formal.
