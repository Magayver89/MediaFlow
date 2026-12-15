# MediaFlow 1.0.0 — candidata P08

MediaFlow é um aplicativo gratuito para Windows x64, sem anúncios ou assinaturas. Use o aplicativo com conteúdo próprio ou para o qual tenha autorização. A distribuição oficial ocorrerá no [GitHub Releases do MediaFlow](https://github.com/Magayver89/MediaFlow/releases) após a homologação.

## ZIP sem instalador

Confira o SHA-256 em `SHA256SUMS.txt`. Extraia o ZIP inteiro para uma pasta local e abra `MediaFlow.exe`. A distribuição sem instalador usa o perfil Windows do MediaFlow, incluindo configurações, banco, histórico e fila. Mantenha as mídias em uma pasta separada dos binários.

O [Microsoft Visual C++ Redistributable x64](https://learn.microsoft.com/pt-br/cpp/windows/latest-supported-vc-redist) é um pré-requisito. Os motores externos são configurados em **Configurações** e exigem ação explícita. A instalação gerenciada do yt-dlp exige a verificação de sua assinatura. Se faltar o verificador confiável, o MediaFlow bloqueia essa operação e mantém as demais opções disponíveis.

## Integridade e avisos

`SHA256.json` inventaria o conjunto original. `mediaflow-update.json` é lido pelo atualizador. `THIRD-PARTY-NOTICES.txt` reúne os avisos incluídos no build Flutter. A candidata usa o esquema SQLite 15 e declara compatibilidade de atualização apenas com esse esquema. A licença do código-fonte do MediaFlow permanece pendente. A assinatura de código e o aceite em Windows limpo ainda estão em validação.

O setup desta candidata destina-se a laboratório, em perfil isolado e sem instalação anterior. O ciclo de reinstalação e desinstalação ainda está em desenvolvimento.
