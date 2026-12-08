# Changelog

## [Unreleased]
- P03-R1 distingue lacunas posicionais de respostas parciais e mantém itens sem identificação indisponíveis para seleção.
- Inspeção estrutural de MP4/MP3 e identificação de artefatos por arquivo observado, com migração aditiva para atestações e revalidação de decisões.
- Perfis isolados com sentinelas e teste nativo do registro de tarefas da P03.
- Pacote `MediaFlow-Windows-x64-P03-R1` publicado como artefato do workflow após a regressão Windows. [Execução nº 12](https://github.com/Magayver89/MediaFlow/actions/runs/48062681086)
- Consulta de metadados de vídeos e playlists do YouTube com seleção, pesquisa e opções de saída globais e individuais.
- Planejamento de nomes e pastas no Windows, verificação de duplicidade e persistência da seleção e das decisões de conflito.
- Migração SQLite 2 para metadados complementares e detalhes das tarefas planejadas.
- Publicação do pacote `MediaFlow-Windows-x64-P03` com manifesto SHA-256 no GitHub Actions. [Execução nº 10](https://github.com/Magayver89/MediaFlow/actions/runs/48055117935)
- Homologação manual da P02-R1 confirmada pelo proprietário com 11/11 cenários aprovados.
- SQLite inicializado em segundo plano ao abrir o aplicativo, com notificação de falha. A recuperação da fila exige propriedade exclusiva na P05.
- Cobertura nativa complementar do encerramento por timeout do processo principal e de duas gerações de descendentes.
- Publicação de `MediaFlow-Windows-x64-P02-R1` com o manifesto SHA-256 do pacote após a regressão Windows x64. [Execução do workflow](https://github.com/Magayver89/MediaFlow/actions/runs/47989686097)
- Persistência SQLite inicial com migração transacional, prevenção de tarefas ativas duplicadas e recuperação do estado da fila.
- Execução de processos Windows com Job Objects, captura de saída, timeout e cancelamento.
- Diagnóstico de SQLite, motores externos, gravação e espaço em Configurações.
- Workflow Windows x64 validado com a publicação do pacote `MediaFlow-Windows-x64-P02` e de seu manifesto SHA-256.
- Estrutura Flutter Desktop para Windows x64 com runner configurado para `MediaFlow.exe`.
- Interface Material 3 em pt-BR com o SVG aprovado, cinco seções e navegação adaptável à largura da janela.
- Configuração de tema claro, escuro ou do sistema, com preferência local.
- Geração do ícone multirresolução, testes automatizados e workflow Windows x64.
- Homologação Windows da P01-R1 com builds Debug e Release, integração nativa, identidade aprovada e 9 de 9 cenários manuais aprovados.
- Publicação do pacote Release Windows x64 e de seu manifesto SHA-256 como artefato do GitHub Actions.
- Baseline de requisitos, arquitetura, backlog, testes e identidade visual do MediaFlow.
- Versão 1.0.0 planejada; nenhuma release publicada.
