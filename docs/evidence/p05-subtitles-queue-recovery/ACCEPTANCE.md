# Roteiro de homologação P05

**P05 READY FOR ACCEPTANCE. Aprovação do proprietário pendente.** Use o pacote Windows x64 do commit `d6fd998e8702222027b2a55f74e4018aa4598ea8`. [Candidata P05](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037/artifacts/16713499714) · [Verificação do pacote](REPORT.md#pacote-windows-hospedado)

1. Em Configurações, confira o padrão de 1 download e 1 conversão. Configure 5 downloads e um limite separado de conversão. Confira os limites do lote e a regra de aplicação ao próximo lote. Ao usar Automático ou hardware, confira a exibição do limite efetivo.
2. Com conteúdo autorizado, selecione um conjunto de pelo menos 50 itens e deixe outros desmarcados. Confira cinco transferências e 45 itens em espera. Aguarde a reposição da primeira vaga, confira o item seguinte e observe a fila de conversão.
3. Pause a fila durante uma transferência e uma conversão. Confira **Pausando…**, o estado seguro e a continuação sem nova seleção. Repita com **Parar** durante unificação e confira que os arquivos concluídos, pendências e origens atestadas continuam disponíveis.
4. Pause, continue e cancele vídeos individuais. Confira que as outras vagas continuam trabalhando. Em caso de falha individual, confirme a nova tentativa explícita ou o reprocessamento de origens verificadas. Confira por fixture o avanço após 429 isolado e a suspensão durante o prazo do provedor.
5. Confira o percentual de 20 sucessos de 50 autorizados, inclusive com o grupo recolhido, pesquisa e limpeza da lista. Os sucessos devem resultar em 40% e os itens ativos devem manter percentuais próprios. Verifique 100% após completar todos e o valor inferior a 100% quando houver falhas.
6. Confira legendas desativadas por padrão, idioma oficial, opção automática, idioma ausente e as opções SRT/VTT. Teste arquivo separado, faixa selecionável MP4, ambos, MP3 e Original. Repita somente uma legenda em falha e confirme que a mídia já publicada permanece concluída.
7. Use a biblioteca para adicionar uma faixa a um MP4 local, com autorização específica. Confirme a reprodução com e sem a legenda, a versão anterior preservada e as opções de abrir arquivo e pasta. Remova somente um artefato de teste autorizado, atualize a biblioteca e valide nova publicação com o mesmo nome.
8. Feche e abra durante um lote controlado. Confira a restauração das pendências, a ausência de execução na abertura e a retomada explícita. Verifique uma publicação incerta com fixture em destino isolado e confirme a preservação dos arquivos quando a identidade é ambígua.
9. Compare com o HTML e os SVGs oficiais em 1024 × 768, 1280 × 720 e 1920 × 1080, temas claro, escuro e sistema. Percorra a navegação por teclado. Verifique contraste, nenhum overflow, alinhamento, rodapé fixo, controles de fila, legendas e biblioteca.

Registre por cenário o resultado, a versão do pacote, limites configurados, quaisquer divergências e evidência sanitizada. A P06 depende de aprovação formal da P05.
