# 0018 — Canal de distribuição e pacote Windows P08

O proprietário definiu `Magayver89/MediaFlow` como repositório único. GitHub Releases será o canal oficial da aplicação gratuita, sem anúncios ou assinaturas. A origem configurada no atualizador P06 permanece a mesma. O proprietário decide a licença do código-fonte e controla a visibilidade do repositório. A auditoria D01 registrou que o GitHub já mostrava o repositório como público na primeira consulta. [Auditoria](../evidence/p08-distribution-release/AUDIT.md)

O pacote `MediaFlow-Windows-x64.zip` funciona sem instalador e usa o perfil existente do Windows. O `SHA256.json` inventaria os arquivos do conjunto original que o atualizador pode preservar. O `mediaflow-update.json` inventaria também `SHA256.json` e será validado pelo parser existente. O digest externo identifica o ZIP inteiro. A versão candidata usa esquema 15 e deixa a lista de esquemas de origem adicionais ausente. Os testes P06 continuam usando um executável 0.1.0 explícito como fixture.

O instalador é compilado por Inno Setup 7.1.1 x64, verificado pelo hash e pela assinatura do fornecedor. Nesta etapa, o setup serve à instalação inicial em um perfil de laboratório. A integração das travas P06 e da reconciliação com reinstalação e desinstalação ainda é necessária para distribuir o instalador a usuários finais. O Visual C++ Redistributable é obtido da Microsoft. Os motores permanecem fora do pacote, com aquisição explícita pelos mecanismos da P06. [Dependências](../distribution/DEPENDENCIES.md)

O CI envia candidatos apenas para a área de artefatos do GitHub Actions. A mudança para distribuição oficial exige homologação em Windows e autorização específica do proprietário.
