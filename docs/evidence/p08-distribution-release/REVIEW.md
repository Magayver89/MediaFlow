# Revisão independente P08

| Escopo | Achados e encaminhamento |
|---|---|
| Windows e distribuição | O setup compila para x64 e o ZIP usa o contrato existente. O setup ainda é de laboratório. Faltam instalação, reinstalação, desinstalação e atualização da candidata em Windows limpo. A revisão identificou uma ambiguidade de buffer na consulta NTFS do setup, resolvida declarando um buffer para o rótulo do volume. |
| Backend e atualização | Os modos de saúde, migração e recuperação continuam separados da configuração inicial. O teste do ZIP usa o parser real. A matriz do atualizador parte da fixture histórica e não substitui testar a instalação inicial 1.0.0 e o rollback pelo atalho dela. |
| Banco e arquivos | A configuração inicial usa o perfil existente e o esquema 15. A seleção inicial valida escrita em NTFS, restringe destinos sobrepostos ao perfil e à instalação e invalida o destino do catálogo após gravar. O setup ainda precisa de integração com o coordenador de execução antes de operar sobre instalações existentes. |
| Segurança e privacidade | A revisão confirmou que o instalador não atesta todos os arquivos após a cópia e mantém a restrição de perfil descartável. O empacotador passou a usar uma lista explícita de arquivos de runtime. A auditoria registrou os metadados pessoais sem reproduzir valores e os compromissos de revisão de assinatura e licenças. |
| Interface e QA | A revisão comparou o SVG com capturas sintéticas nos temas e resoluções solicitados. Identificou que adiar não retornava ao Início e que a pasta escolhida não era exibida no assistente. Os ajustes corrigiram a navegação, a exibição do destino e o isolamento das fixtures. Ainda faltam ensaios nativos das ações e dos estados de instalação de motores. |
| Licenciamento e marca | Avisos de terceiros e fontes de pré-requisitos inventariados. Licença do código-fonte, assinatura da candidata e disponibilidade da marca continuam pendentes. Nenhum parecer jurídico conclusivo foi emitido. |

Os pareceres independentes examinaram a implementação e os artefatos preliminares somente em leitura. Os testes e a compilação estão registrados separadamente no [relatório de execução](REPORT.md).

Uma segunda revisão conferiu a candidata local `644194145ca5ada6a693ca56e2fd55950ba283e3`. As seis somas externas, os 18 arquivos do ZIP e suas entradas nos dois manifestos conferiram. Os quatro PE do ZIP e o setup são x64. O inventário e os avisos extraídos conferiram. Essa revisão não executou o instalador nem examinou seu conteúdo interno.
