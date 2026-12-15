# Inventário da candidata Windows x64

| Conjunto | Conteúdo atestado |
|---|---|
| `MediaFlow-Windows-x64.zip` | `MediaFlow.exe`, `MediaFlowProcessHost.exe`, `flutter_windows.dll`, `sqlite3.dll`, dados e assets Flutter, `THIRD-PARTY-NOTICES.txt` e os dois manifestos internos. |
| Instalação inicial de laboratório | Mesmo conjunto de runtime do ZIP e inventário original `SHA256.json`. O setup cria os atalhos selecionados. O manifesto `mediaflow-update.json` pertence ao pacote de atualização. |
| Arquivos de distribuição | Notas de versão, avisos, os dois manifestos e `SHA256SUMS.txt`. As listas de membros e os tamanhos exatos são produzidos pelo empacotador para cada compilação. |
| Pré-requisitos externos | Visual C++ Redistributable x64, motores gerenciados e verificador de assinatura quando necessário. Os componentes saem de fontes verificadas e ficam fora do setup e do ZIP. |

O CI confere a versão do aplicativo, o PE x64 e a correspondência da DLL Release com o SDK. O validador Dart usa os mesmos parsers do atualizador. O manifesto da instalação original exclui a si próprio. O manifesto de atualização inclui o inventário original e exclui a si próprio. `SHA256SUMS.txt` cobre os arquivos de distribuição e exclui a si próprio. [Dependências](../../distribution/DEPENDENCIES.md)
