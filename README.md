# Próspero

[![Testes](https://github.com/Cris042/Prospero/actions/workflows/testes.yml/badge.svg)](https://github.com/Cris042/Prospero/actions/workflows/testes.yml)
[![Segurança](https://github.com/Cris042/Prospero/actions/workflows/seguranca.yml/badge.svg)](https://github.com/Cris042/Prospero/actions/workflows/seguranca.yml)

Simulador de bolsa com quatro microsserviços. Uma ordem sai da boleta, passa pelo risco, encontra contraparte no livro de ofertas e termina em posição, razão em partidas dobradas e liquidação em D+2.

É um projeto de estudo sobre sistemas distribuídos: **como manter dinheiro e posição corretos quando mensagens atrasam, processos caem e eventos se repetem**. Usa cinco ações fictícias, sem dados reais nem integração com bolsas, e sobe inteiro com Docker Compose.

## Veja funcionando

| Vídeo | O que mostra |
|---|---|
| [SAGA: sucesso, recusa e falha](docs/videos/Prospero-video-1-saga.mp4) (2 min) | Uma ordem executada, outra recusada pelo risco e o middle office derrubado no meio do fluxo |
| [Observabilidade](docs/videos/Prospero-video-2-observabilidade.mp4) (2 min) | Painéis, alertas e um trace que atravessa os quatro serviços |
| [Preço do ativo](docs/videos/Prospero-video-3-preco-ativo.mp4) (1,5 min) | Como o próximo negócio define o preço e o túnel de ±10% barra um salto |

A [apresentação em PDF](Prospero.pdf) resume o projeto em 16 páginas.

## Arquitetura

```mermaid
flowchart LR
    UI["Angular"] -->|REST e WebSocket| FO["Front office<br/>ordens e estado visível"]
    FO -->|risco.comandos| MO["Middle office<br/>risco e reservas"]
    MO -->|risco.resultados| FO
    MO -->|matching.comandos| ME["Matching engine<br/>livro em memória"]
    ME -->|matching.eventos| BO["Back office<br/>posição, razão, D+2"]
    ME -->|matching.eventos| FO
    ME -->|matching.eventos| MO
    BO -->|liquidacao.eventos| MO
```

Os serviços só conversam por Kafka, e cada um tem o próprio PostgreSQL. Não há HTTP nem banco compartilhado entre eles.

| Pasta | Responsabilidade |
|---|---|
| `front-office/` | Recebe ordens e cancelamentos, guarda o estado visível da ordem e envia atualizações por WebSocket |
| `middle-office/` | Valida e reserva saldo e custódia, admite a ordem no matching e libera ou compensa recursos |
| `matching-engine/` | Livro com prioridade preço-tempo, log e snapshots; ordens Market, Limit, Stop, Stop Limit e OCO |
| `back-office/` | Negócios, posição, resultado, razão em partidas dobradas, liquidação e conciliação |
| `frontend/` | Interface Angular, testes E2E e o runner que executa cenários escritos em planilha |
| `ferramentas/` | API de carga e robô formador de mercado, em Go |
| `contratos/` | Exemplos versionados das mensagens Kafka, usados nos testes dos quatro serviços |
| `infra/`, `scripts/`, `docs/` | Observabilidade, automação e documentação |

**Stack:** Java 26 com Quarkus, Kafka, PostgreSQL, Redis, Angular, Go, OpenTelemetry, Prometheus, Grafana, Loki e Jaeger.

## Como a consistência é mantida

- **SAGA:** o front office inicia o fluxo e acompanha o estado da ordem; depois da reserva, é o middle office que admite a ordem no matching. Não há orquestrador central do início ao fim ([ADR-013](docs/adrs/ADR-013-matching-execucao.md)).
- **Reserva antes do livro:** nenhuma ordem chega ao matching sem saldo ou custódia presos.
- **Outbox:** a mensagem é gravada na mesma transação do efeito e só é publicada depois do commit.
- **Idempotência:** uma mensagem reentregue não repete reserva, negócio nem lançamento.
- **Timeout não libera reserva:** sem resposta conhecida, a ordem fica pendente até reconciliar.
- **Replay determinístico:** reprocessar o log do matching gera os mesmos bytes e os mesmos identificadores.
- **Sem `double`:** valores financeiros usam decimal exato, e um teste de arquitetura impede o contrário.

## Resultados medidos

Medição de 2026-10-28 em uma máquina local (WSL2, 12 CPUs, 8 GB), com 1000 amostras:

| Medida | p50 | p99 | Meta de p99 | Resultado |
|---|---|---|---|---|
| Matching, por comando | 0,17 ms | 0,61 ms | < 1 ms | Cumprida |
| Boleta até o negócio | 35 ms | 223,7 ms | < 50 ms | **Não cumprida** |

Ajustes posteriores baixaram a mediana da boleta, mas não a cauda. A análise por etapa e os demais requisitos estão no [fechamento da V01](docs/v01-validacao.md).

## Limites do simulador

| Aspecto | Tratamento |
|---|---|
| Mercado | Uma bolsa, cinco ativos, sem leilões nem circuit breaker |
| Custos | Sem corretagem, emolumentos ou impostos |
| Liquidação | D+2 simulada, sem câmara externa |
| Infraestrutura | Um nó de Kafka e um banco por serviço, sem alta disponibilidade |
| Segurança do canal | Kafka sem TLS, aceito apenas no ambiente local |

## Conceitos de mercado na prática

| Conceito | Significado no simulador |
| --- | --- |
| Livro, bid e ask | Livro reúne ofertas em aberto por ativo. Melhor bid é a maior compra; melhor ask é a menor venda. O último negócio pode diferir dos dois. |
| Spread | Diferença entre melhor ask e melhor bid, quando ambos existem; não confundir spread com variação do último preço. |
| Profundidade e liquidez | Quantidade disponível em cada nível e acumulada; pouca oferta nos melhores preços permite que uma ordem consuma vários níveis. |
| Market e Limit | Market busca execução na liquidez disponível, sujeita aos limites definidos no contrato; Limit fixa o preço máximo de compra ou mínimo de venda e pode deixar saldo em aberto conforme validade. |
| Stop e Stop Limit | Gatilho condiciona a entrada da ordem; Stop é associado a execução a mercado e Stop Limit a uma ordem limitada. O gatilho usa o último negócio, e a igualdade aciona. |
| Stop Loss, Take Profit e OCO | Proteções vinculadas; execução de uma perna afeta a elegibilidade da outra. As duas pernas usam uma única reserva. |
| Dia, IOC e FOK | Dia vale na sessão definida; IOC executa o disponível e cancela o saldo; FOK exige execução integral elegível ou nenhuma. |
| Execução parcial e total | Uma ordem pode gerar vários negócios. A soma de executado, cancelado e saldo se conserva, e uma reentrega não vira negócio novo. |
| Long, short e PnL | Posição positiva é comprada; negativa é vendida. Redução realiza resultado; exposição remanescente tem resultado não realizado conforme cotação válida e regra de marcação. |

### Impacto de mercado: uma ordem pequena atravessa o livro

No exemplo abaixo, o último negócio inicial é `100,00`. Uma compra Market de `0,10` consome `0,05` a `100,00`, `0,03` a `100,10` e `0,02` a `100,30`. O último negócio passa a `100,30`, variação de `+0,3%` contra aquela referência; a **média desta execução** é `100,09`. O efeito vem da profundidade disponível, não do tamanho absoluto da ordem.

![Exemplo didático de consumo de três níveis de venda](docs/c4/livro-market-exemplo.svg)

Valores e quantidades são fictícios, sem custos, apenas para explicar a mecânica. O recorte omite bids: não permite calcular spread. A média dos três negócios desta compra também não é o VWAP do dia da RF06 nem o preço médio total da posição do investidor.

## Subir o ambiente

Pré-requisitos: Docker Engine com Compose v2 e Python 3. A máquina deve comportar os containers e a compilação; builds sequenciais reduzem o pico de memória. JDK e Node são instalados nas imagens, sem precisar alterar o Java do host.

```bash
python3 scripts/preparar-ambiente.py
docker compose config --quiet
COMPOSE_PARALLEL_LIMIT=1 docker compose build
docker compose up -d --wait --wait-timeout 240
python3 scripts/verificar-ambiente.py
```

O primeiro comando cria `.env` com credenciais aleatórias sem sobrescrever arquivo existente. As portas são exclusivas deste projeto e ficam publicadas somente em `127.0.0.1`. Nenhum banco, Kafka ou Redis é exposto ao host. Os nomes técnicos usam `prospero`, sem acento.

| Componente | Endereço local |
| --- | --- |
| Angular | http://localhost:4200 |
| Front office | http://localhost:8081/q/swagger-ui/ |
| Middle office | http://localhost:8082/q/swagger-ui/ |
| Matching engine | http://localhost:8083/q/swagger-ui/ |
| Back office | http://localhost:8084/q/swagger-ui/ |
| Grafana | http://localhost:13000 |
| Prometheus | http://localhost:19090 |
| Jaeger | http://localhost:16687 |
| Loki — prontidão | http://localhost:13100/ready |
| OpenTelemetry Collector — saúde | http://localhost:14333 |

Grafana: usuário `admin`, senha em `GRAFANA_ADMIN_PASSWORD` no `.env` local. Além da fundação e do painel técnico de carga, a V01a provisiona quatro dashboards operacionais: [ordens](infra/grafana/dashboards/ordens.json), [risco/reservas](infra/grafana/dashboards/risco.json), [matching/mercado](infra/grafana/dashboards/matching.json) e [back office/liquidação](infra/grafana/dashboards/back-office.json); a validação integral e os vereditos dos RNFs estão em [docs/v01-validacao.md](docs/v01-validacao.md). Cada um informa fontes e lacunas; não substituem a conciliação financeira por APIs. As [regras locais](infra/prometheus/alertas.yml) aparecem em `http://localhost:19090/alerts`, sem notificações externas; condições, janelas e recuperação estão no [HLD](docs/hlds/HLD-001-arquitetura-prospero.md#painéis-e-alertas-operacionais--v01a). Jaeger usa memória nesta etapa; seus traces se perdem ao reiniciar. Demais dados de infraestrutura usam volumes nomeados do projeto.

## Desenvolvimento e testes

Com **JDK 26**, cada microsserviço funciona sem depender do POM da raiz:

```bash
cd front-office
./mvnw verify
```

Na raiz, `./mvnw verify` agrega os quatro builds. Com RAM limitada e outros projetos ativos, prefira executar cada serviço separadamente: o reator pode acumular memória entre módulos. Os testes de contrato usam HTTP com banco/Kafka desativados apenas no perfil de testes; a verificação Compose testa as dependências reais. Se o host tiver outra versão de Java, execute pelo container:

```bash
docker run --rm --memory=1g --cpus=2 \
  --user "$(id -u):$(id -g)" \
  -e MAVEN_USER_HOME=/tmp/maven \
  -e MAVEN_OPTS="-Xmx384m -XX:ActiveProcessorCount=2 -Duser.home=/tmp/prospero" \
  -v "$PWD:/workspace" -w /workspace/front-office \
  eclipse-temurin:26.0.2.1_1-jdk-noble sh ./mvnw -B -ntp verify
```

Repita o comando com o diretório de cada microsserviço. O exemplo mantém o cache Maven temporário dentro do container; um cache privado montado pode evitar novos downloads.

Angular requer Node 24.16.0 ou outra versão compatível com Angular 22.2.3:

```bash
cd frontend
npm ci
npm test -- --watch=false
npm run format:check
npm run build
npm start
```

`npm start` usa proxy para as APIs locais nas portas 8081–8084. A validação estática complementar roda com `python3 scripts/verificar-estrutura.py` na raiz. O runner de planilhas da P03 usa três abas e executa por API: veja [contrato, exemplo e comandos](frontend/README.md#runner-xlsx--contrato-p03). `docker compose build runner-planilhas` e `docker compose run --rm --no-deps -T runner-planilhas` executam o exemplo técnico com a stack já disponível. O ai-memory já está instalado; veja [configuração e ativação dos hooks](docs/rules.md#memória-e-retomada).

Carga, robô formador de mercado e runner de planilhas: [notas técnicas](docs/notas-tecnicas.md#módulos-de-teste).

## Operação local

```bash
docker compose ps
docker compose logs --tail=80 front-office
docker compose stop
docker compose start
```

`stop` preserva containers e dados. `docker compose down` remove containers/redes, preservando volumes nomeados. Não use `down -v` para uma parada normal: apaga os dados locais. Para subir só um microsserviço com seu banco e Kafka, use `docker compose up -d --build front-office`.

## Documentação

- [Índice da documentação](docs/README.md)
- [Requisitos](docs/prds/PRD-001-simulador-prospero.md), [desenho dos serviços](docs/hlds/README.md) e [decisões de arquitetura](docs/adrs/README.md)
- [Fechamento da V01](docs/v01-validacao.md): evidências por requisito e roteiro de demonstração
- [Roadmap](docs/roadmap.md) e [notas técnicas](docs/notas-tecnicas.md)
- [Regras do projeto](docs/rules.md) e [agentes de IA usados no desenvolvimento](docs/agentes/README.md)
