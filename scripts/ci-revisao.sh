#!/usr/bin/env bash
set -euo pipefail
python3 scripts/preparar-ambiente.py
python3 scripts/verificar-documentacao.py
python3 scripts/verificar-estrutura.py
python3 scripts/verificar-contratos.py
python3 -B -m unittest discover -s scripts/tests -p 'test_*.py'
# Gate de qualidade: reprova só falha nova ou pior que a baseline; --sem-git porque o checkout é raso.
python3 scripts/verificar-qualidade.py --gate --baseline scripts/verificar-qualidade-baseline.json --sem-git
docker compose config --quiet
docker compose -f docker-compose.yml -f docker-compose.carga.yml --profile carga config --quiet
docker compose -f docker-compose.yml -f docker-compose.robo.yml --profile robo config --quiet
npm --prefix frontend ci --no-fund --no-audit
npm --prefix frontend run format:check
# Verifica Go sem modificar os fontes e sem resolver módulos externos.
for ferramenta in carga robo; do
  docker run --rm --user "$(id -u):$(id -g)" --memory=1g --cpus=2 --pids-limit=128 \
    --network=none --read-only --tmpfs /tmp:rw,size=536870912 \
    -e GOCACHE=/tmp/go-build -e GOTOOLCHAIN=local \
    -v "$PWD/ferramentas/$ferramenta:/src:ro" -w /src \
    golang:1.27.5-bookworm@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e sh -ec 'test -z "$(gofmt -l .)"; go vet ./...'
done
printf '%s\n' 'Revisão determinística: documentação, skills, fronteiras, qualidade, Compose e formatação conferidos.'
