#!/usr/bin/env bash
# Chave primaria + ANALYZE no PostgreSQL do DW, com tempos separados (etapas 8 e 9).
# Ajuste CONTAINER, BANCO, USUARIO e o nome da tabela fato conforme o legado.
set -euo pipefail
CONTAINER="${CONTAINER:-postgres-dw}"
BANCO="${BANCO:-enem}"
USUARIO="${USUARIO:-postgres}"
PSQL="docker exec -i $CONTAINER psql -U $USUARIO -d $BANCO -v ON_ERROR_STOP=1 -q"

t() { date +%s.%N; }

A=$(t); $PSQL -c "ALTER TABLE fato_2023 ADD PRIMARY KEY (nu_inscricao);"; B=$(t)
$PSQL -c "ANALYZE;"; C=$(t)

printf "chave_primaria_s=%.1f analyze_s=%.1f\n" "$(echo "$B - $A" | bc)" "$(echo "$C - $B" | bc)" | tee -a analyze_postgres_tempo.txt
