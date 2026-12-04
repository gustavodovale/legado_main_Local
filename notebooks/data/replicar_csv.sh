#!/bin/bash
# replicar_csv.sh: gera o CSV de uma escala (5x, 10x...) a partir do CSV original.
#
# Uso:   ./replicar_csv.sh ENTRADA.csv FATOR SAIDA.csv [SEPARADOR]
# Ex.:   ./replicar_csv.sh MICRODADOS_ENEM_2023.csv 5  MICRODADOS_ENEM_2023_5x.csv
#        ./replicar_csv.sh MICRODADOS_ENEM_2023.csv 10 MICRODADOS_ENEM_2023_10x.csv
#
# Regra do identificador (NU_INSCRICAO):
#   - cópia 0 (a original): fica igual, então um nu_inscricao do 1x existe em todas as escalas;
#   - cópia c (1 a 9): recebe o número da cópia como prefixo (ex.: 230001234567 -> 1230001234567).
#   O prefixo muda o tamanho do identificador, então nenhuma cópia colide com a original
#   nem com as outras. Vale para FATOR de 1 a 10.
#
# O arquivo é processado byte a byte (awk), sem converter a codificação (latin-1 ou UTF-8).

set -euo pipefail

if [ "$#" -lt 3 ]; then
  sed -n '2,15p' "$0"
  exit 1
fi

ENTRADA=$1
FATOR=$2
SAIDA=$3
SEP=${4:-';'}

[ -f "$ENTRADA" ] || { echo "ERRO: arquivo não encontrado: $ENTRADA"; exit 1; }
case "$FATOR" in
  [1-9]|10) ;;
  *) echo "ERRO: o fator deve ser de 1 a 10 (recebido: $FATOR)"; exit 1 ;;
esac
[ "$ENTRADA" != "$SAIDA" ] || { echo "ERRO: a saída não pode ser o próprio arquivo de entrada."; exit 1; }

# descobre em que coluna está NU_INSCRICAO
COL=$(head -n 1 "$ENTRADA" | tr -d '\r' | awk -F"$SEP" '{
  for (i = 1; i <= NF; i++) { g = $i; gsub(/"/, "", g); if (g == "NU_INSCRICAO") { print i; exit } }
}')
[ -n "$COL" ] || { echo "ERRO: coluna NU_INSCRICAO não encontrada (separador '$SEP'?)."; exit 1; }
echo ">> NU_INSCRICAO está na coluna $COL; separador '$SEP'; fator ${FATOR}x"

# confere se os valores vêm sem aspas (o prefixo só é seguro sem aspas)
AMOSTRA=$(sed -n '2p' "$ENTRADA" | awk -F"$SEP" -v c="$COL" '{print $c}')
case "$AMOSTRA" in
  \"*) echo "ERRO: o identificador vem entre aspas ($AMOSTRA); ajuste o script antes de usar."; exit 1 ;;
esac
echo ">> exemplo de identificador: $AMOSTRA"

head -n 1 "$ENTRADA" > "$SAIDA"
for ((c = 0; c < FATOR; c++)); do
  echo ">> cópia $c de $((FATOR - 1))..."
  if [ "$c" -eq 0 ]; then
    tail -n +2 "$ENTRADA" >> "$SAIDA"
  else
    tail -n +2 "$ENTRADA" | awk -F"$SEP" -v OFS="$SEP" -v col="$COL" -v p="$c" '{ $col = p $col; print }' >> "$SAIDA"
  fi
done

LINHAS=$(wc -l < "$SAIDA")
echo ">> pronto: $SAIDA ($LINHAS linhas, incluindo o cabeçalho)"
ls -lh "$SAIDA"
