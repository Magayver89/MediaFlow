# MediaFlow — Validação nativa da P01-R1

Validação de 08/12/2026. O executável homologado corresponde ao commit `836e8058e7b2b742b5eb430967c049d6ea7b2512`.

## Evidências fornecidas pelo proprietário

| Verificação | Resultado comunicado |
|---|---|
| Flutter Doctor e Visual Studio Community 2026 | Toolchain Windows reconhecida |
| Build Windows Release e Debug | PASS nos dois modos |
| Inicialização nativa | PASS |
| Identidade visual | APPROVED |
| Homologação manual | 9/9 PASS |
| Testes Flutter | 11/11 PASS |
| Geração do ICO | 1/1 PASS |
| Integração nativa Windows | 1/1 PASS |
| GitHub Actions | SUCCESS |

Saída da integração nativa fornecida pelo proprietário para `flutter test --no-pub -d windows integration_test`.

```text
✓ Built build\windows\x64\runner\Debug\MediaFlow.exe
01:27 +1: All tests passed!
```

## Verificações executadas pelo agente

- O checkout começou limpo em `main`, alinhado a `origin/main` no commit homologado.
- `flutter doctor -v` reconheceu `windows-x64` no Windows 11, Flutter 3.44.0, Dart 3.12.0, Visual Studio Community 2026 18.12.1 e Windows SDK 10.0.26100.0.
- O SHA-256 calculado de `build/windows/x64/runner/Release/MediaFlow.exe` coincide integralmente com o valor informado pelo proprietário.

```text
AB63DF6F9D267265BD39676EDAD8301FFF1D7A4565C7E29A50A2495E00AAC764
```

| Inspeção do Release local | Valor verificado |
|---|---|
| Cabeçalho PE | `Machine = 0x8664` (x64) e `OptionalHeader.Magic = 0x020B` (PE32+) |
| Nome do produto e descrição | `MediaFlow` |
| Nome interno e nome original | `MediaFlow` e `MediaFlow.exe` |
| Versões de produto e arquivo | `0.1.0+1` nas cadeias do recurso e `0.1.0.1` nos campos numéricos |
| Idioma do recurso de versão | Português (Brasil) |
| Ícone incorporado | Grupo 101 em pt-BR. Os recursos PNG coincidem byte a byte com o ICO gerado do SVG aprovado em 16, 20, 24, 32, 40, 48, 64, 128 e 256 px. |
| SVG do pacote | Idêntico ao SVG aprovado no repositório. |
| Manifesto local | 13 arquivos Release conferidos por caminho, tamanho e SHA-256. O gerador rejeitou um diretório sem o executável obrigatório. |
| Workflow | YAML e configuração de publicação conferidos localmente. |
| Formatação Dart e análise Flutter | PASS. 19 arquivos conferidos, nenhum ajuste de formatação e nenhuma ocorrência do analisador. |
| Testes Flutter e geração do ICO | 11/11 e 1/1 PASS em nova execução. |
| Integração nativa Windows | 1/1 PASS em nova execução, após gerar o `MediaFlow.exe` Debug. |

Os recursos do executável foram abertos como dados pelas APIs Windows `LoadLibraryExW` e `FindResourceExW`. Os metadados vieram de `VersionInfo` do PowerShell. Os hashes foram calculados com `Get-FileHash` e a lista do pacote foi conferida de forma independente com Python.

## Validação automatizada

- Execução original no commit `836e8058e7b2b742b5eb430967c049d6ea7b2512` com estado **Success**, confirmado pelo agente no GitHub Actions. [Execução 47971868707](https://github.com/Magayver89/MediaFlow/actions/runs/47971868707).
- Execução do workflow atualizado no commit `4388ec24f09bb176016d20cbb1d57074073c6b3e` com estado **Success**. O job verificou a arquitetura PE x64, executou os testes e a integração nativa, gerou o manifesto e publicou o pacote. [Execução 47979572876](https://github.com/Magayver89/MediaFlow/actions/runs/47979572876).
- O serviço confirmou o upload de 14 arquivos, incluindo o `SHA256.json` do CI, em um ZIP de 12.371.880 bytes. SHA-256 do ZIP informado pelo GitHub Actions `46860EE5E802968B9874901D52B4682FAC6D31B372EA6CC8B35FCB0606F30000`. [Passo de upload](https://github.com/Magayver89/MediaFlow/actions/runs/47979572876/job/147185308276#step:14:15) · [Artefato MediaFlow-Windows-x64-P01](https://github.com/Magayver89/MediaFlow/actions/runs/47979572876/artifacts/16132187679).

## Manifesto de integridade

O [manifesto das evidências](SHA256.json) registra hashes dos documentos e arquivos de configuração em UTF-8 com fim de linha LF e de todos os 13 arquivos do Release local em bytes originais. O digest do ZIP remoto vem do registro de upload do GitHub. O Chrome bloqueou o redirecionamento para o armazenamento do artefato, por isso a confirmação remota se baseia no log e no digest publicados pelo serviço. O histórico de publicação fica nos artefatos do GitHub Actions do repositório.
