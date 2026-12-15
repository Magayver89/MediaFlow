# Roteiro de homologação P06-R3

Usar a candidata Windows x64 do CI e perfis de teste. Conferir o commit e o SHA-256 do pacote no manifesto antes de executar os ensaios.

1. Abrir Início, Downloads e Configurações nos três temas. Comparar a coluna de configurações, a navegação, a barra inferior, as mensagens e a navegação por teclado com as capturas.
2. Testar o Firefox com um perfil fictício autorizado. Desconectar, trocar a identidade do diretório e confirmar que a aplicação pede nova autorização. Verificar que miniaturas inválidas mantêm o placeholder.
3. Consultar atualizações com fila ativa, perfil ocupado e publicação incerta. Conferir os controles desabilitados ou a mensagem do bloqueio. Resolver o bloqueio antes de repetir.
4. Usar os pacotes do laboratório para acompanhar preparação, saúde, abertura e confirmação. Repetir com interrupção e recuperação. Conferir que o SQLite e a fila permanecem consistentes e que a execução exige ação explícita.
5. Repetir a evolução SQLite do laboratório e confirmar que o rollback incompatível preserva as gravações posteriores.
6. Reverter um motor gerenciado e restaurar sua configuração manual em perfis isolados. Repetir após configurar outra origem e confirmar a recusa quando um membro tiver sido substituído no mesmo caminho.
7. Exportar o diagnóstico sanitizado e limpar logs técnicos, conferindo a preservação da fila e das publicações pendentes.

A confirmação formal do proprietário encerra a P06 e é condição para a P07. [Relatório](REPORT.md)
