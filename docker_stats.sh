#!/usr/bin/env bash
# Amostra docker stats a cada 1 s e grava em CSV. Rodar em segundo plano durante cada execucao.
# Uso: ./docker_stats.sh <arquivo.csv> <conteiner1> [conteiner2 ...]
#   iniciar:  ./docker_stats.sh q5_frio_ciclo1.csv trino-demo minio-storage postgres-catalog & PID=$!
#   parar:    kill $PID
set -euo pipefail
SAIDA="$1"; shift
echo "timestamp,container,cpu_pct,mem_usage,mem_pct" > "$SAIDA"
while true; do
  TS=$(date +%s.%N)
  docker stats --no-stream --format "{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}}" "$@" \
    | sed "s/^/$TS,/" >> "$SAIDA"
done
