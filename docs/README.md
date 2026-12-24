# Documentação do Próspero

Manter o mínimo que orienta escopo, qualidade de código, arquitetura e segurança. Execução local: [README do projeto](../README.md). Histórico de relatórios, pesquisas, capturas e refinamentos: PRs do [roadmap](roadmap.md) e [Git anterior à consolidação](https://github.com/Cris042/Prospero/tree/bd707fa972aa36c6811fa00d13ad73c3073721c1/docs).

| Pasta | Finalidade vigente |
| --- | --- |
| [prds/](prds/PRD-001-simulador-prospero.md) | Escopo, regras de negócio, RFs/RNFs e aceite. |
| [hlds/](hlds/README.md) | Desenho do ecossistema, fronteiras dos quatro serviços e API técnica de carga em Go. |
| [adrs/](adrs/README.md) | Decisões, alternativas, consequências e substituições. |
| [c4/](c4/README.md) | Arquitetura, Kafka, SAGA, observabilidade, modelo de domínio e livro didático; fontes editáveis. |
| [agentes/](agentes/README.md) | Perfil portátil do agente C4. |
| [skills/](skills/README.md) | Gatilhos das skills e inventário de proveniência/checksums. |

| Arquivo | Finalidade |
| --- | --- |
| [rules.md](rules.md) | Padrões de código/segurança, contribuição, documentação, CI e memória. |
| [playbook-desenvolvimento.md](playbook-desenvolvimento.md) | Guia seletivo com 60 tópicos, exemplos e trade-offs. |
| [roadmap.md](roadmap.md) | Dependências, critérios futuros, estado e PRs; inclui P06. |
| [notas-tecnicas.md](notas-tecnicas.md) | Pareceres e explicações que saíram do README; parte é anterior à implementação. |
| [v01-validacao.md](v01-validacao.md) | Fechamento da V01: matriz de evidências RNF01–RNF08, execução local, medição do RNF04 e roteiro de demonstração. |
| [libs.md](libs.md) | Dependências adotadas, versões e evidência de uso. |
| [README.md](README.md) | Este índice. |

Guia de memória, CI e documentação foram incorporados às regras. Resultados e pareceres novos ficam no PR, com resumo na memória; não criar pasta substituta de relatórios. Atualizar somente fontes afetadas e preservar planejado, implementado e comprovado como estados distintos.
