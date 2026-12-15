# Instruções para agentes — MediaFlow

Leia SPEC.md, PLAN.md, TASKS.md, TESTS.md e MEMORY.md antes de alterar código. Os requisitos aprovados prevalecem sobre decisões técnicas provisórias. Trabalhe em incrementos pequenos; atualize documentação e evidências no mesmo PR. Não marque teste como PASS sem execução real, nem declare release pronta sem build e aceite Windows. Registre limitações e decisões em MEMORY.md.

- Flutter/Dart desktop Windows x64, pt-BR, Material 3, temas claro/escuro/sistema. Riverpod é escolha técnica inicial, revisável.
- Separe UI, domínio, serviços externos e persistência; use interfaces injetáveis e processos simulados nos testes.
- Execute ferramentas externas por caminho absoluto e lista de argumentos, sem shell; valide URLs, caminhos e entradas. Não concatene comandos. Trate UTF-8, stdout/stderr concorrentes, exit codes, timeouts e cancelamento de árvore de processos.
- Não registre nem versione cookies, tokens, credenciais, dados pessoais, bancos locais, mídias ou caminhos reais de usuários. Não desative proteção do navegador nem tente contornar verificações de acesso. Autenticação somente com autorização explícita e meios suportados.
- É proibido capturar automaticamente o desktop ou janelas externas ao MediaFlow, incluindo GitHub Desktop, navegadores com perfis reais, gerenciadores de senhas, terminais, documentos e outras aplicações. Comprove operações Git com comandos, SHAs e estado da árvore. Gere imagens do MediaFlow somente em testes de widgets, com dados sintéticos e renderização delimitada ao widget.
- Não sobrescreva arquivos sem confirmação. Nunca exclua a origem antes de validar o destino. Nunca inclua ID, número, canal ou qualidade automaticamente no nome do arquivo.
- Atualize componentes somente de fontes oficiais, com integridade verificável e rollback. Revise licenças de redistribuição.
- Rodar format, analyze, testes e build Windows conforme disponibilidade; anexar evidência sanitizada. Bloqueios externos não são PASS. Não faça downloads reais sem autorização e conteúdo apropriado.
- Não envie binários de terceiros nem arquivos gerados ao Git. Não faça push forçado. Não altere o escopo aprovado sem registrar e solicitar aprovação quando houver impacto funcional.
