# Notas técnicas e pareceres

> Estas notas saíram do README em 2026-12-24 sem mudança de conteúdo. Parte delas foi escrita **antes** da implementação e fala no futuro de recursos que já existem. Para o estado atual, use o [README](../README.md), os [ADRs](adrs/README.md) e o [fechamento da V01](v01-validacao.md).

## Decisões técnicas e cenários de domínio

As explicações abaixo descrevem o destino e seus trade-offs. Não são relato de negociação ou testes financeiros já executados.

<details>
<summary>Escritor único por ativo e determinismo</summary>

Prioridade preço-tempo depende da sequência de comandos. Um escritor por livro evita escritores concorrentes naquele estado; ativos distintos podem ter processamento paralelo. Isso não elimina corridas de reservas, cancelamento, rebalanceamento ou publicação. Replay reproduz negócios somente se sequência, relógio, desempates, IDs e recuperação forem controlados; a meta de latência exige medição própria. Ativo quente ainda limita a capacidade da sua sequência.

</details>

<details>
<summary>Reentrega Kafka e negócio contado uma única vez</summary>

O desenho exige identidade estável do evento/negócio e deduplicação na mesma transação que grava negócio, razão e posição. Uma inserção condicional, como ON CONFLICT quando aplicável, só protege o fluxo se efeitos dependerem da inserção e todos forem atômicos; ignorar conflito e atualizar posição novamente continuaria incorreto. A composição exata do ID e o esquema serão definidos nas RFs. Produtor idempotente ou transação Kafka não estendem a garantia automaticamente ao banco ou livro em memória.

</details>

<details>
<summary>Risco aprovado com matching indisponível ou validade expirada</summary>

A publicação/entrega deve ser recuperável e a ordem deve permanecer com pendência explícita. Retomar exige log retido, offsets coerentes e reconstrução consistente do livro. O nome exato do estado público ainda depende do contrato; não presumir estado “enviada” como já implementado. Expiração Dia, timeout ou pedido de cancelamento não provam ausência de execução: reconciliar a corrida e liberar apenas saldo elegível com resultado conhecido.

</details>

<details>
<summary>Reserva antes do matching e proteção de ordens Market</summary>

Sem proteção atômica, duas ordens podem usar o mesmo recurso disponível. O MO deve reservar antes da admissão ao matching e ajustar consumo/liberação após resultados conhecidos. A RF04a ([ADR-012](adrs/ADR-012-risco-reservas-saga.md)) define a reserva: Limit/Stop Limit de compra por quantidade × limite; Market e Stop de compra pelo teto do túnel (o ME não poderá executar acima dele na RF05); venda exige custódia (sem short); par OCO com uma reserva. A ordem fica `RECEBIDA` até o MO responder `RESERVADA` ou `REJEITADA` com motivo; sem resposta, não há liberação por timeout.

</details>

<details>
<summary>PostgreSQL, Redis e persistência do livro</summary>

Saldo/reserva e razão precisam de transações locais que preservem invariantes; projeções de cotação podem tolerar atraso declarado. PostgreSQL mantém os dados transacionais dos contextos proprietários; o livro do ME deriva do log Kafka e snapshots, com PostgreSQL apenas de suporte. A projeção de cotações usa PostgreSQL do FO; Redis permanece candidato a cache futuro medido, sem autoridade de risco. Chamar os usos de “CP” e “AP” é simplificação: comportamento sob partição precisa ser definido por operação, e Redis/Kafka únicos não dão HA. Livro em memória, log e snapshots exigem protocolo de recuperação; o PostgreSQL do ME não substitui o log no caminho crítico.

</details>

<details>
<summary>Preço médio, redução e virada de long para short</summary>

O comportamento pretendido distingue aumento, redução e abertura do lado oposto. Aumento recalcula média ponderada; redução realiza PnL contra a média anterior; ao cruzar zero, a sobra abre o novo lado pelo preço da execução. Escalas, arredondamento e detalhes da virada ainda serão fixados na RF07. Dois cenários **independentes**, ambos partindo de long 10 a preço médio 100, ilustram a regra, sem custos:

| Operação ilustrativa | Resultado realizado | Posição restante |
| --- | --- | --- |
| Vender 4 a 110 | 4 × (110 − 100) = 40 | Long 6, preço médio 100. |
| Vender 15 a 110 | 10 × (110 − 100) = 100 | Short 5, preço médio 110; o resultado futuro desse novo lado depende da cotação/fechamento. |

PnL não realizado é marcação da exposição ainda aberta; não é caixa liquidado. Negociação e liquidação são etapas diferentes, com reconciliação de caixa/custódia em D+2 conforme calendário do ADR-016.

</details>

<details>
<summary>Ordem pequena, impacto, slippage e preço médio da execução</summary>

No exemplo do livro, 0,10 consome três níveis porque há pouca quantidade nos melhores asks. O último negócio fica em 100,30, mas a média da compra é 100,09; comparar ambos explica impacto e diferença entre referência e preço efetivamente obtido. Esses números dependem dos níveis fornecidos, não representam propriedade universal de uma ordem de 0,10. A referência usada para medir slippage deve ser explícita.

</details>

<details>
<summary>Triagem de incidente com métricas, traces e logs</summary>

Hoje o painel provisionado informa coleta técnica por up. No fluxo futuro, iniciar por vazão/ordens por estado e motivo, tempo por etapa e lag/backlog para localizar a espera; então seguir a trajetória de uma ordem no Jaeger e os logs correlacionados no Loki. Distinguir rejeição de negócio, erro de transporte, saturação do gerador e espera legítima por contraparte. Não inventar valor zero para uma série ausente nem assumir que os dashboards financeiros já existem.

</details>

<details>
<summary>Estratégia de testes do matching e recuperação</summary>

A RF05a cobre núcleo/preço-tempo, preço passivo, parciais, IOC/FOK e propriedades determinísticas; RF05b acrescenta integração, replay, reservas e cenários por API/planilha. RF05c acrescenta stops/cascatas, com integração de stops simples na RF05c.2 em validação; OCO/fechamento integrado continuam pendentes e cancelamento segue na RF10. Livro elegível não pode permanecer cruzado e quantidade se conserva. Publicação parcial, posse, retenção e recuperação têm evidências separadas do núcleo; resultados reais e limites ficam no roadmap/PR. jqwik/Testcontainers permanecem alternativas, sem dependências novas adotadas.

</details>

## Recuperação, concorrência, desempenho e segurança — pareceres

Cinco propostas foram avaliadas por **cinco agentes distintos**, confrontando requisitos, código e fontes oficiais. São desenhos/recomendações com as ressalvas abaixo; esta avaliação histórica não executou benchmark nem falhas financeiras. Reservas e autenticação local foram implementadas depois, na RF04, e matching nas fatias RF05a/b; liquidação e arquivamento seguem futuros. O estado atual fica no roadmap.

| Proposta | Parecer | Motivo e aplicação no Próspero |
| --- | --- | --- |
| Liquidação/notas como jobs resistentes a queda | Válida com ressalvas | Job persistente e claim atômico antes do efeito; processando abandonado vai para desconhecido/revisão e não é refeito automaticamente. Liquidação local confirma efeito/conclusão/outbox juntos; envio externo continua incerto sem confirmação confiável. Notas ainda são proposta de produto |
| Limites contra write skew | Válida com ressalvas | Preferência inicial a validar: controle por conta/recurso atualizado atomicamente junto da reserva. Lock na conta ou serializable são alternativas com protocolo comum e tratamento de conflito; snapshot isolation sozinho não protege soma de reservas distintas |
| Medir matching antes de otimizar | Válida | JMH para núcleo puro; async-profiler e carga integrada para CPU, alocação, espera e contenção. O perfil deve mostrar o gargalo; alocação/serialização não são causas comprovadas hoje |
| HMAC/mTLS e Argon2 | Válida com distinções | HMAC autentica conteúdo; TLS mútuo no Kafka protege conexões cliente–broker e combina com ACLs. Não são equivalentes. Argon2id é candidato somente se adotarmos senhas locais |
| Arquivar histórico e relatórios SQL em lotes | Válida com correção | Preservar registros originais e validar restauração antes de retirar cópia quente. Relatórios usam agregações/sumários; UPDATE apenas em projeções/estado mutáveis, sem reescrever negócios ou razão |

**Jobs:** claim não prova efeito concluído; expiração não prova ausência de execução. Reconciliação reconhece resultado durável sem refazer e bloqueia worker antigo antes de eventual nova tentativa autorizada. A proposta não adiciona envio real de notas ou provedor externo. [Estados, limites e testes futuros](hlds/HLD-005-back-office.md#jobs-recuperáveis-de-liquidação--avaliação-para-rf08).

**Concorrência:** duas reservas de70 sobre disponível100 ilustram o write skew se ambas confirmarem em linhas diferentes. `FOR UPDATE` não renova snapshot antigo em `REPEATABLE READ`; todos os escritores precisam proteger a mesma invariante. `SERIALIZABLE` pode abortar e exige repetir a transação inteira com limites/idempotência. [Alternativas e teste em duas conexões](hlds/HLD-003-middle-office.md#limites-concorrentes-e-write-skew--avaliação-para-rf04).

**Desempenho:** medir com mesmos dados, correção/replay, JDK, heap e CPU; JMH usa aquecimento/forks, enquanto perfil integrado distingue fila, núcleo e publicação. O laboratório respeita o orçamento e não exige privilégios globais. [Protocolo e fontes JMH/async-profiler](hlds/HLD-004-matching-engine.md#medir-antes-de-otimizar--laboratório-proposto).

**Criptografia:** manter MO → ME → BO. MAC não cifra nem impede replay; TLS termina no broker e não assina o registro persistido. Chaves/certificados e deduplicação precisam de contratos. Kafka atual é PLAINTEXT; não há senhas de usuários a migrar. [Ameaças, mecanismos e critérios futuros](hlds/HLD-001-arquitetura-prospero.md#eventos-autenticados-e-senhas--avaliação-de-mecanismos).

**Histórico e relatórios:** arquivo frio não substitui backup; partição destacada não aparece automaticamente na consulta ao pai. Consulta sob demanda deve declarar recuperação/indisponibilidade, com autorização e paginação. SQL por conjuntos evita carregar tudo e atualizar linha a linha; coordenação limitada de lotes continua permitida. [Política proposta, fechamento e testes](hlds/HLD-005-back-office.md#histórico-frio-e-fechamento-por-conjuntos--avaliação-para-rf08).

## Regras de risco sem novo deploy — avaliação

A proposta para o middle office é permitir alterar limites de forma controlada, com versão e auditoria. **Para limites numéricos com fórmulas estáveis, recomendamos primeiro parâmetros tipados/versionados e estratégias Java.** Uma DSL é candidata quando o analista precisa mudar combinações de condições; CEL Java restrito e compilador autoral foram comparados no [ADR-008](adrs/ADR-008-politicas-risco.md). A decisão de adotar DSL permanece pendente; MO implementa risco/reservas com parâmetros locais e regras Java (ADR-012), sem compilador dinâmico.

Se adotada, aplicação proposta: escrever regra → tokens → árvore com precedência → tipos/unidades → otimização de constantes → instruções verificadas de VM de pilha. Compilar ao publicar versão e avaliar programa imutável por ordem, com `e`/`ou` em curto-circuito, sem reflexão/I/O/loops. `2%` representa razão decimal exata `0.02`, sem double; `patrimonio e var_95` deve ser recusado se as variáveis forem monetárias. Esses nomes são exemplos, sem fonte de VaR implementada. Não há medição que sustente “microssegundos”.

Cada decisão usa uma versão inteira; ativação é atômica e rollback vale para decisões futuras. Reserva, limites concorrentes, deduplicação e outbox continuam protegidos pela transação do MO: a DSL decide, não movimenta recursos. Fonte/hash/versão do compilador permitem auditoria; erros nunca autorizam a ordem por padrão. [Motivos, pipeline e testes futuros](adrs/ADR-008-politicas-risco.md), [aplicação no desenho do MO](hlds/HLD-003-middle-office.md#políticas-alteráveis-sem-deploy--proposta-em-avaliação).

### Cache LRU e Caffeine — resultado da análise

“LRU Cache (146)” é um [exercício do LeetCode](https://leetcode.com/problems/lru-cache/), não um erro identificado no Próspero. A análise independente não encontrou cache artesanal nos módulos Java. O Redis atual usa `maxmemory 48mb` e `allkeys-lru` no container de 96 MiB; é apenas candidato a cache medido; a projeção de cotações da RF06 usa o PostgreSQL do FO. Uma eventual adoção de cache precisa tratar evicção e ausência, sem assumir que AOF impede remoção. [Configuração real](../docker-compose.yml), [desenho FO](hlds/HLD-002-front-office.md), [evicção Redis](https://redis.io/docs/latest/develop/reference/eviction/).

`HashMap` + lista duplamente ligada implementa LRU com busca média e movimentação/remoção O(1), mas exige sincronização conjunta sob concorrência. Se precisarmos de cache local Java, Caffeine é candidato com W-TinyLFU e limites de tamanho/peso/expiração; não foi adotado. Não há evidência que justifique mais um cache hoje. Peso não é teto exato de heap; cache local não muda a política Redis. [Política Caffeine](https://github.com/ben-manes/caffeine/wiki/Efficiency), [limites](https://github.com/ben-manes/caffeine/wiki/Eviction).

Reservas, deduplicação, SAGA, ordens ativas e resultados necessários do runner não podem desaparecer por popularidade. Medir memória, hits/misses e `evicted_keys` antes de escolher outra política. Nenhuma falha de cache/OOM foi reproduzida nesta avaliação.

## Módulos de teste

| Módulo | Finalidade e estado |
| --- | --- |
| Runner XLSX no frontend — P03 | Implementado: abas `Carga`, `Passos` e `Resultados`, chamadas exclusivamente por API, capturas, asserções tipadas e polling com prazo. O exemplo atual consulta identidade dos quatro serviços; não executa negociação |
| API de carga em Go — P06 | Etapa A em implementação/revisão: controle autenticado, executor técnico limitado e painel de métricas. Cenários financeiros/falhas dependem das RFs; [contrato e limites](hlds/HLD-006-api-carga.md) |
| Testes internos e E2E | Complementam planilhas com domínio, precisão, concorrência, persistência, arquitetura e interface; não são substituídos pela carga |

Com a stack já disponível, executar o exemplo XLSX pela raiz:

```bash
docker compose build runner-planilhas
docker compose run --rm --no-deps -T runner-planilhas
```

O runner é ferramenta opt-in do perfil `testes`, sem porta e sem acesso direto a SQL/Kafka/Redis. Para execução local com Node/dependências instalados:

```bash
npm --prefix frontend run test:runner
npm --prefix frontend run runner -- runner/exemplos/fundacao.xlsx --config runner/exemplos/local.json --cenario front-office
```

Saída JSON no stdout; códigos de saída: `0` sucesso, `1` cenário falhou, `2` entrada/configuração inválida. Credenciais ficam fora do Git. [Contrato completo, limites e exemplos](../frontend/README.md#runner-xlsx--contrato-p03).

### API de carga técnica — P06, etapa A

A ferramenta em `ferramentas/carga` usa Go 1.27.3, `net/http` e executor nativo, com [OpenAPI](../ferramentas/carga/openapi.json) explícito. A etapa A oferece carga sobre `GET /api/v1/sistema` dos quatro MS, uma execução global, até cinco estágios, 60 s, 100 RPS, 16 VUs, 32 chamadas em voo e 6000 chamadas. No modo fechado, RPS limita oportunidades globais e VUs limita ocupação; se os VUs estiverem bloqueados, a vazão diminui. VUs não comprovam usuários autenticados. O relatório separa oferta prevista/percorrida, contagens, quantis e janelas com duração planejada e observada; aquecimento e medição não se sobrepõem. [Decisão e experimento](adrs/ADR-006-api-carga.md), [contrato completo](hlds/HLD-006-api-carga.md).

Com a stack local já disponível, preparar as chaves e iniciar somente a ferramenta:

```bash
python3 scripts/carga.py preparar
docker compose -f docker-compose.yml -f docker-compose.carga.yml --profile carga build api-carga
docker compose -f docker-compose.yml -f docker-compose.carga.yml --profile carga up -d --no-deps api-carga
python3 scripts/carga.py baseline
```

A primeira fatia da etapa B acrescenta somente leituras financeiras: `ATIVOS`/`ORDENS` no FO, `CARTEIRA` no MO e `POSICOES`/`NEGOCIOS`/`RAZAO` no BO. O campo opcional `cenario` vem de catálogo fechado; listas consultam a primeira página de20. Omitir o campo mantém identidade técnica e o hash anterior. Cada oferta ainda é uma chamada HTTP; estes cenários não enviam ordens, preparam carteiras ou comprovam negócios concluídos.

Para habilitar leitura financeira, com a configuração local já existente, emita tokens de leitura e recrie a ferramenta fora de uma execução ativa:

```bash
python3 scripts/carga.py preparar
python3 scripts/carga.py preparar-financeiro --conta CONTA-002 --validade 3600
docker compose -f docker-compose.yml -f docker-compose.carga.yml --profile carga up -d --no-deps --force-recreate api-carga
python3 scripts/carga.py iniciar --plano ferramentas/carga/plano-leitura-carteira.json
```

A chave financeira permanece no processo operador. Cinco arquivos individuais contêm apenas bearers curtos de leitura, montados no Go sem entrar em plano, relatório, métricas ou stdout. `preparar` cria arquivos vazios sem exigir configuração financeira; isso mantém os cenários financeiros desabilitados e preserva a etapa A. Validade precisa cobrir calendário, timeout e margem de5s. Tokens são carregados ao iniciar: após renovar arquivos, recrie a API para atualizar os binds. `baseline` continua reservado a IDENTIDADE.

A API fica em `127.0.0.1:8090`; o listener de métricas `9091` é interno, sem publicação no host. O perfil `carga` é opt-in e não inicia no Compose padrão. Na CI isolada, um overlay próprio habilita somente o smoke integrado de 12 GETs lógicos do catálogo, com preflight real, portas dinâmicas e orçamento administrativo separado; isso não mede capacidade. Resultados e limitações ficam no [PR #51](https://github.com/Cris042/Prospero/pull/51). O container usa 384 MiB/1 CPU, usuário 65532, filesystem somente leitura e nenhum socket Docker/banco. `.carga-local/` guarda artefatos privados com diretório `0700`; as chaves e os cinco arquivos opcionais de leitura ficam `0444` para os binds individuais do UID 65532, sem montar o diretório inteiro. Demais artefatos permanecem privados; não versionar esse diretório.

O script no host verifica orçamento e saúde de Prometheus (`/-/ready`), Grafana (`/api/health`) e Collector (`/`) nos endpoints próprios de leitura antes de emitir atestado HS256 de até 30 s, vinculado à instância e ao plano, com nonce de uso único e `telemetria:true`. O atestado não reserva recursos. Enviá-lo em `X-Prospero-Preflight` ou `autorizacao` do corpo; ambos juntos resultam em `400`. Chaves de controle e preflight são distintas. O [painel técnico](../infra/grafana/dashboards/carga.json) usa métricas reais do processo Go e JVM; API e gerador compartilham o processo. Fontes detalhadas de host/cgroups, disco/rede, DB/Kafka/outbox continuam ausentes e não aparecem como zero. Esta etapa não mede negociação nem comprova RNF04.

O teste futuro combinará rampas abertas/fechadas, saturação e queda/retorno de MS. Medirá oferta, admissão durável e conclusão separadamente, além de backlog, tempo de recuperação e reconciliação dos IDs/quantidades/reservas/negócios/lançamentos. Outbox e deduplicação atômicas com os efeitos, SAGA persistida e replay controlado são a estratégia planejada; timeout não autoriza liberar reserva ou declarar sucesso. O harness externo controla as falhas; a API de carga não recebe shell/socket Docker. Os cenários com escrita financeira dependem das RFs, isolamento, orçamento persistente e reconciliação; permanecem futuros. A fatia de leituras não conclui P06 ou V01. [Matriz de falhas e consistência](hlds/HLD-006-api-carga.md#desempenho-com-falhas-e-consistência-entre-serviços).

O controle da ferramenta usa JWT com **HS256 fixado pelo servidor**: rejeita `none`, algoritmo divergente e assinatura/claims inválidas antes de admitir execução. O token não escolhe a política. Exemplo de biblioteca mal configurada pertence apenas à demonstração isolada/teste negativo, sem opção de bypass na API. [Contrato de segurança](hlds/HLD-006-api-carga.md#segurança-implantação-e-orçamento), [RFC 8725](https://www.rfc-editor.org/rfc/rfc8725.html).

### Robô formador de mercado — RF05d.2

`ferramentas/robo` (Go 1.27.3, só biblioteca padrão) cota níveis fixos de compra e venda pela CONTA-004, com carteira sintética grande e não preparável, e repõe apenas o nível executado. Ele é opt-in e fala só com o FO, com token próprio que nunca passa pelo Nginx:

```bash
python3 scripts/preparar-ambiente.py   # gera FO_TOKEN_ROBO e .robo-local/token
docker compose -f docker-compose.yml -f docker-compose.robo.yml --profile robo up -d --wait robo-formador
docker compose -f docker-compose.yml -f docker-compose.robo.yml --profile robo exec robo-formador /robo-formador --estado
```

`ROBO_ATIVOS` (`TICKER:REFERENCIA:TICK:QUANTIDADE`, padrão `ALFA3:10.00:0.01:100`), `ROBO_NIVEIS`, `ROBO_DISTANCIA_TICKS`, `ROBO_PASSO_TICKS` e `ROBO_INTERVALO_MS` ajustam a grade. O estado (`ATIVO`, `ESGOTADO`, `AGUARDANDO_ENCERRAMENTO`, `FO_INDISPONIVEL` ou `CREDENCIAL_RECUSADA`) e os contadores saem só pelo `exec`, sem porta publicada: o robô vive numa rede interna compartilhada apenas com o FO, que é recriado na primeira inclusão do arquivo. Ao atingir o teto de 1000 ordens da sessão ou faltar saldo/custódia, para em `ESGOTADO` até a sessão seguinte, sem recarga até a RF08. Ofertas DIA vivas de sessão anterior bloqueiam a nova grade até o encerramento manual (a detecção cobre as 1100 ordens mais recentes da conta, o mesmo orçamento de páginas do ciclo). Após renovar o token (`preparar-ambiente.py`), reinicie o container. [Regras e limites](adrs/ADR-013-matching-execucao.md#detalhamento-técnico-do-robô--rf05d2-2026-10-22).

### Destaque: durabilidade custa I/O — medir fsync antes de dimensionar

> **Commit síncrono com `fsync=on` aguarda o WAL durável pelo método configurado.** Num exemplo simplificado de flush de 0,55 ms, uma conexão sequencial teria teto aproximado de **1.818 commits/s**, antes dos demais custos. Isso não é benchmark do Próspero nem valor universal de SSD SATA. [WAL PostgreSQL 16](https://www.postgresql.org/docs/16/runtime-config-wal.html).

Group commit compartilha sincronizações entre commits concorrentes. Mais conexões podem aumentar vazão, mas 200 conexões não garantem 20.000 operações/s. Pool maior e lotes limitados no relay são variáveis de experimento; medir espera, locks, CPU, I/O e idade da outbox antes de aumentar. Uma ordem pode exigir vários commits. [Group commit](https://www.postgresql.org/docs/16/wal-configuration.html).

> **Não extrapolar fsync de NVMe local para EBS/Persistent Disk.** Armazenamento em rede pode ter latência maior; medir o volume real do WAL com `pg_test_fsync`, em arquivo de teste exclusivo e operação controlada. Não apontar para WAL existente. Isso compara sincronizações, não comprova TPS financeiro. Nenhuma medição foi executada nesta entrega. [Procedimento e fontes](hlds/HLD-006-api-carga.md#destaque-wal-fsync-e-group-commit), [pg_test_fsync](https://www.postgresql.org/docs/16/pgtestfsync.html).

Kafka normalmente usa page cache/flush do SO, sem fsync por mensagem. O perfil replicado **proposto** combina fator 3, `acks=all`, `min.insync.replicas=2` e produtor idempotente; abaixo do mínimo ISR, novas publicações não devem ser confirmadas. Isso não produz atomicidade entre bancos/Kafka nem proteção contra perda de todas as cópias. **Hoje há um único broker**, sem essa redundância; os serviços financeiros implementados usam outbox e recuperação conforme os ADRs. [Estratégia e limites](hlds/HLD-006-api-carga.md#kafka-replicação-não-é-fsync-por-mensagem), [Kafka](https://kafka.apache.org/41/operations/hardware-and-os/).

### GC do front office: quanto da alocação vira pausa?

**Não existe conversão fixa de MB/s em pausa.** JSON/eventos/listas podem morrer rapidamente ou permanecer vivos; heap, retenção e CPU determinam parte do custo. Medir alocação estimada, dados vivos, pausas STW, trabalho concorrente e p99 HTTP na mesma janela. Exemplo aritmético: 120 pausas de 5 ms em 60 s representam 1% parado, sem provar que o p99 da aplicação é bom. Não há medição de “centenas de MB/s” no projeto.

O [ADR-007](adrs/ADR-007-coletor-gc.md) propõe **G1 como primeiro baseline**, com foco no equilíbrio entre vazão e pausas. A escolha final depende de evidências; nenhuma flag foi alterada.

| Coletor | Quando comparar | Limite relevante |
| --- | --- | --- |
| G1 — `-XX:+UseG1GC` | Baseline para equilibrar vazão e pausas | Objetivo de pausa não é garantia; ainda há STW e possível Full GC |
| Parallel — `-XX:+UseParallelGC` | Prioridade em vazão | Coleta STW pode piorar cauda; pouca CPU limita paralelismo |
| ZGC — `-XX:+UseZGC` | Prioridade em pausas curtas | Trabalho concorrente disputa CPU e precisa folga de heap; não garante p99 HTTP |

Fontes: [guia de coletores Java 26](https://docs.oracle.com/en/java/javase/26/gctuning/available-collectors.html), [tuning G1](https://docs.oracle.com/en/java/javase/26/gctuning/garbage-first-garbage-collector-tuning.html). As três flags são alternativas, nunca simultâneas.

| Configuração | O que faz |
| --- | --- |
| `MaxRAMPercentage=65` — atual | Define teto percentual de heap pela ergonomia; aproximadamente 250 MiB no limite de 384 MiB. RSS inclui também memória nativa |
| `InitialRAMPercentage=15` — atual | Dimensiona heap inicial percentual |
| `ActiveProcessorCount=2` — atual | Informa dois processadores à JVM, embora a quota seja 1 CPU; não concede capacidade extra |
| `-Xms` / `-Xmx` — ensaio | Heap inicial/máximo explícitos; preservar folga nativa e evitar conflito involuntário com percentuais |
| `MaxGCPauseMillis=N` — ajuste posterior | Objetivo para G1/Parallel, sem garantia; não controla a pausa do ZGC |
| `-Xlog:gc*,safepoint:stdout:time,uptime,level,tags` — diagnóstico | Logs para medir/coordenar pausas com latência; limitar volume e avaliar custo |

As opções de diagnóstico/tuning ainda não estão aplicadas. Comparar mesmo build, heap, quota, dados e carga; depois reduzir alocações/retenção identificadas por perfil e variar heap/CPU separadamente. Logs GC/JFR limitados, CPU/throttling, RSS, erros e latência determinam a escolha. [Flags e protocolo completos](adrs/ADR-007-coletor-gc.md#o-que-cada-configuração-faz).
