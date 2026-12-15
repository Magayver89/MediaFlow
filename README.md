# MediaFlow

![MediaFlow](assets/logos/mediaflow.svg)

**DOWNLOAD • CONVERT • PLAY** — Sua mídia, do seu jeito.

Aplicativo desktop Windows x64 em Flutter/Dart para download autorizado, conversão e gerenciamento de vídeos, áudios, playlists e legendas do YouTube. Gratuito, sem anúncios, com processamento local.

## Estado

**P01-R1 APPROVED — READY FOR P02.** A estrutura inicial foi homologada pelo proprietário em Windows x64. Consulte o [aceite da P01-R1](docs/evidence/p01-r1-native-validation/ACCEPTANCE.md).

**P02-R1 APPROVED — READY FOR P03.** O proprietário confirmou 11 de 11 cenários manuais e autorizou a P03 no commit `874f1a5`. [Registro do aceite](docs/evidence/p03-metadata-and-playlists/REPORT.md#aceite-da-p02-r1)

**P03-R1 APPROVED — READY FOR P04.** O proprietário confirmou 17/17 cenários manuais e autorizou o início da P04. [Registro do aceite](docs/evidence/p04-download-and-conversion/REPORT.md#aceite-da-p03-r1)

**P04 READY FOR REVIEW.** O Release Windows x64 passou na regressão local e no GitHub Actions. A homologação manual da P04 aguarda o proprietário. [Relatório e evidências](docs/evidence/p04-download-and-conversion/REPORT.md)

**P04-R1 READY FOR ACCEPTANCE.** A ação **Tentar converter novamente** abre uma nova tentativa com faixas verificadas localmente e mantém as origens. Uma tarefa de publicação incerta exige reconciliação. A homologação manual aguarda o proprietário. [Revisão P04-R1](docs/evidence/p04-r1-review/REPORT.md)

**P04-R3 READY FOR ACCEPTANCE.** A candidata corrige os quatro apontamentos da homologação unificada. [Relatório da P04-R3](docs/evidence/p04-r3-workspace-fixes/REPORT.md) · [Medições de desempenho](docs/evidence/p04-r2-performance/REPORT.md)

**P04-R4 APPROVED.** O proprietário homologou os sete cenários em 11/12/2026 e autorizou a P05. [Aceite formal](docs/evidence/p04-r4-final-corrections/ACCEPTANCE.md) · [Acompanhamento da P05](docs/evidence/p05-subtitles-queue-recovery/REPORT.md)

**P05 READY FOR ACCEPTANCE.** O pacote Windows x64 passou no CI e a conferência do ZIP preserva o vínculo com o commit compilado. A homologação formal da P05 aguarda o proprietário. [Pacote P05](https://github.com/Magayver89/MediaFlow/actions/runs/49204820037/artifacts/16713499714) · [Roteiro de homologação](docs/evidence/p05-subtitles-queue-recovery/ACCEPTANCE.md)

**P05-R1 READY FOR ACCEPTANCE.** A revisão aplica a proteção contra publicações incertas a todo o perfil, incluindo operações independentes de legenda e tentativas antigas. O Release e as capturas foram conferidos após o download. [Relatório](docs/evidence/p05-r1-review/REPORT.md) · [Candidata P05-R1](https://github.com/Magayver89/MediaFlow/actions/runs/49302412642/artifacts/16761545171)

**P05-R1 APPROVED.** Homologação formal em 14/12/2026, com 17 cenários aprovados. [Aceite do proprietário](docs/evidence/p05-r1-review/OWNER-ACCEPTANCE.md).

**P06-R3 APPROVED. P07 AUTHORIZED.** O proprietário confirmou os 16 cenários em 15/12/2026. [Aceite formal](docs/evidence/p06-r3-acceptance/OWNER-ACCEPTANCE.md). [Pacote Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/49578716090/artifacts/16901116992) · [Roteiro de homologação](docs/evidence/p06-r3-acceptance/ACCEPTANCE.md)

Em **Configurações → Desempenho e conversão**, o diagnóstico mostra GPUs e testa cada encoder com um clipe sintético. O modo Automático prefere remux quando possível. Quando é preciso recodificar, ele prioriza encoders de hardware que passaram no teste para o perfil e resolução. O perfil padrão é Equilibrado. [Desempenho da P04-R2](docs/evidence/p04-r2-performance/REPORT.md)

Em **Início**, consulte links e organize vídeos individuais e playlists na lista restaurada pelo SQLite. Selecione os itens, ajuste a saída e use **Iniciar download (N)** para autorizar o conjunto elegível. A barra fixa oferece **Pausar**, **Continuar fila** e **Parar**. O cabeçalho da playlist calcula o percentual pelos sucessos e pelo total autorizado no lote indicado. **Limpar lista** preserva arquivos, histórico e autorizações pendentes.

Em **Downloads**, pesquise arquivos publicados e consulte integridade, localização, tentativas e histórico da fila. As ações de legenda permitem consultar idiomas disponíveis, baixar somente a legenda e acrescentar uma faixa selecionável a um MP4 verificado. Em **Configurações**, os limites de downloads e conversões são independentes e cada novo lote congela seus limites. O padrão é uma vaga por etapa.

A área de trabalho organiza a seleção por playlist e mantém as ações de início e limpeza acessíveis enquanto a lista rola. Configure a saída de cada playlist pelo menu do grupo. A configuração individual prevalece sobre a da playlist, que prevalece sobre a global. Ao escolher **Original — sem conversão**, a extensão faz parte do plano. O arquivo único conserva o SHA-256 da origem e as faixas separadas são unificadas por cópia de streams. MP4 continua como padrão.

## Desenvolvimento no Windows x64

Use **Continuar fila** para retomar itens pendentes após resolver um bloqueio. Na abertura, o aplicativo carrega o trabalho pendente e reconcilia registros comprováveis sob a trava do perfil. **Atualizar biblioteca** verifica o destino e inativa associações com ausência comprovada. **Histórico de ausentes** consulta os registros anteriores. Em Configurações, **Limpar pastas temporárias** verifica as pastas registradas com identidade comprovável.

Use Flutter 3.44.0 estável com Dart 3.12.0 e Visual Studio com a carga de trabalho **Desenvolvimento para desktop com C++**. O diagnóstico do Flutter lista os componentes necessários.

```powershell
flutter doctor -v
flutter pub get --enforce-lockfile
./scripts/test-isolated-windows.ps1 -Suite Icon
flutter run -d windows
```

Os comandos abaixo validam o código e compilam em modo release a partir da raiz do projeto.

```powershell
dart format --output=none --set-exit-if-changed lib test integration_test scripts
flutter analyze --no-pub
./scripts/test-isolated-windows.ps1 -Suite Unit
./scripts/test-isolated-windows.ps1 -Suite Icon
./scripts/test-isolated-windows.ps1 -Suite Publication
flutter build windows --no-pub
./scripts/test-isolated-windows.ps1 -Suite Native
```

O alvo de compilação é `build/windows/x64/runner/Release/MediaFlow.exe`. Gere o ícone após obter as dependências em um novo checkout e após qualquer alteração aprovada no SVG.

O workflow Windows x64 publica o diretório Release como artefato `MediaFlow-Windows-x64-P04-R4-Final`. O pacote inclui um manifesto com o commit do build e o SHA-256 de cada arquivo. As suítes no CI usam perfis Windows temporários. [Workflow Windows x64](.github/workflows/p01-windows.yml) · [Verificação de isolamento](scripts/test-isolated-windows.ps1)

**P04-R4 READY FOR ACCEPTANCE.** A consolidação reúne retomada explícita da fila, avanço após HTTP 429, limpeza de staging e sincronização da biblioteca. [Baixar a candidata Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/48829999127/artifacts/16546573784) · [Relatório](docs/evidence/p04-r4-final-corrections/REPORT.md) · [Manifesto SHA-256](docs/evidence/p04-r4-final-corrections/SHA256.json)

[Baixar MediaFlow-Windows-x64-P04-R4](https://github.com/Magayver89/MediaFlow/actions/runs/48699460305/artifacts/16480502555) · [Manifesto SHA-256](docs/evidence/p04-r4-modern-workspace-native-download/SHA256.json)

[Baixar MediaFlow-Windows-x64-P04-R3](https://github.com/Magayver89/MediaFlow/actions/runs/48686122403/artifacts/16474494412) · [Manifesto SHA-256](docs/evidence/p04-r3-workspace-fixes/SHA256.json)

[Baixar a candidata anterior MediaFlow-Windows-x64-P04-R2-Unified](https://github.com/Magayver89/MediaFlow/actions/runs/48463970044/artifacts/16362592514)

[Baixar a candidata de desempenho MediaFlow-Windows-x64-P04-R2](https://github.com/Magayver89/MediaFlow/actions/runs/48457423760/artifacts/16360191736)

[Baixar MediaFlow-Windows-x64-P04-R1](https://github.com/Magayver89/MediaFlow/actions/runs/48124399612/artifacts/16198560128)

O SQLite é inicializado em segundo plano ao abrir o aplicativo. Se a abertura falhar, o aplicativo informa o problema e mantém a interface disponível. Para verificar o banco novamente ou sondar os motores e o destino, abra **Configurações → Diagnóstico do sistema**. **Continuar fila** retoma os itens elegíveis por ação explícita. Em caso de HTTP 429, a fila registra o erro no vídeo atingido e segue com o próximo autorizado. A recuperação avançada após encerramento abrupto está prevista na P05. [Fontes e licenças dos motores](docs/decisions/0004-engine-discovery-and-diagnostics.md)

## Documentação
- [SPEC](SPEC.md): requisitos.
- [PLAN](PLAN.md): arquitetura e fases.
- [TASKS](TASKS.md): backlog.
- [TESTS](TESTS.md): critérios de aceite.
- [MEMORY](MEMORY.md): decisões.
- [AGENTS](AGENTS.md): instruções para agentes de desenvolvimento.
- [Identidade visual](docs/identity/IDENTITY.md).
- [Arquitetura](docs/architecture/README.md).

## Stack
Flutter Desktop, Dart, Material 3, Riverpod (proposta técnica), SQLite, yt-dlp, FFmpeg, FFprobe, Deno, Inno Setup. Windows 10/11 x64 como alvo inicial. Sem servidor obrigatório.

Use apenas conteúdos cujo download seja autorizado e respeite as condições de acesso e direitos autorais. O aplicativo não promete contornar verificações ou restrições de plataformas.

Versão planejada: 1.0.0. Licença de distribuição ainda não definida.

## Revisão P06-R1

A P06-R1 parte da implementação parcial publicada e trata os gates de atualização, restauração, diagnóstico e validação integrada. A P07 continua condicionada ao aceite formal. [Relatório P06-R1](docs/evidence/p06-r1-completion/REPORT.md)

## Revisão P06-R2

A revisão fortalece a autorização de perfil Firefox, o carregamento de miniaturas e a confirmação operacional da atualização. Os ensaios em perfis sintéticos verificam recuperação, rollback e compatibilidade do SQLite. [Relatório da R2](docs/evidence/p06-r2-final-gates/REPORT.md)

## Revisão P06-R3

A revisão valida falhas e interrupções dos motores, a recuperação do atualizador e os estados da interface. O relatório identifica o pacote validado e o roteiro para homologação. [Relatório da R3](docs/evidence/p06-r3-acceptance/REPORT.md) · [Roteiro](docs/evidence/p06-r3-acceptance/ACCEPTANCE.md)

## P07

**Vários links** abre uma revisão de vídeos e playlists com seleção, duplicados e escolha de escopo. A duração dos itens selecionados aparece no rodapé. Ctrl+L foca o link e Ctrl+F foca a pesquisa da área atual.

Em **Configurações → Comportamento do aplicativo**, os controles de links copiados, minimização para a bandeja e notificações começam desativados. O monitor oferece links para revisão. A bandeja permite restaurar a mesma janela e controlar a fila. A saída com execução ativa pede confirmação.

**P07 APPROVED. P08 AUTHORIZED.** O proprietário confirmou os 12 cenários em 15/12/2026. [Aceite formal](docs/evidence/p07-usability-tray-notifications/OWNER-ACCEPTANCE.md). [Pacote Windows x64](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301/artifacts/16924998190) · [144 capturas sintéticas](https://github.com/Magayver89/MediaFlow/actions/runs/49632465301/artifacts/16924858258) · [Roteiro P07](docs/evidence/p07-usability-tray-notifications/ACCEPTANCE.md)

## P08

[Referências de distribuição e configuração inicial](docs/design/p08/README.md). A versão 1.0.0 está em preparação para distribuição gratuita, sem anúncios ou assinaturas, pelo [GitHub Releases do MediaFlow](https://github.com/Magayver89/MediaFlow/releases). O ZIP sem instalador utiliza o perfil Windows existente. A licença do código-fonte permanece pendente. A publicação oficial exige homologação da P08 e autorização específica. [Dependências e licenças](docs/distribution/DEPENDENCIES.md) · [Auditoria P08-D01](docs/evidence/p08-distribution-release/AUDIT.md)

[Guia da candidata para Windows x64](docs/distribution/USO.md) · [Inventário de distribuição](docs/evidence/p08-distribution-release/INVENTORY.md)
