#!/usr/bin/env bash
# rodar_ciclos.sh: conduz os ciclos de medicao (fria + quente) de uma arquitetura e escala.
#
# O QUE AUTOMATIZA
#   - a partida fria (./lake.sh frio) antes de cada execucao fria
#   - o docker_stats.sh com o nome padrao do arquivo, iniciado e parado nos momentos certos
#   - o registro dos tempos em bloco de notas (.txt, no formato do DBeaver) e em planilha (.csv)
#   - a conferencia do numero de linhas devolvidas e a protecao contra sobrescrever arquivos
# O QUE CONTINUA MANUAL (nenhum script faz isso pelo DBeaver)
#   - desconectar e conectar a conexao do DBeaver depois da partida fria
#   - executar a consulta no DBeaver e colar aqui a linha de status que ele mostra
#
# USO (na pasta do projeto da arquitetura, onde estao lake.sh e docker_stats.sh):
#   ./rodar_ciclos.sh lh 2x          Lakehouse, escala 2x
#   ./rodar_ciclos.sh dw 2x          Duas camadas (legado), escala 2x
# RETOMAR depois de uma interrupcao:
#   QUERIES="3 4 5" ./rodar_ciclos.sh lh 2x
#   QUERIES="3" CICLO_INICIAL=2 ./rodar_ciclos.sh lh 2x
set -uo pipefail

ARQ="${1:-}"; ESC="${2:-}"
case "$ARQ" in
  lh) NOME=lakehouse; CONTS="trino-demo minio-storage postgres-catalog" ;;
  dw) NOME=legado;    CONTS="postgres-dw-legado" ;;
  *)  echo "Uso: ./rodar_ciclos.sh <lh|dw> <1x|2x|4x>"; exit 1 ;;
esac
[ -n "$ESC" ] || { echo "Uso: ./rodar_ciclos.sh <lh|dw> <1x|2x|4x>"; exit 1; }

QUERIES="${QUERIES:-1 2 3 4 5}"
CICLOS="${CICLOS:-5}"
CICLO_INICIAL="${CICLO_INICIAL:-1}"
PREFIXO="${ARQ}_${ESC}"
TXT="medicoes_${NOME}_${ESC}.txt"
CSV="medicoes_${NOME}_${ESC}.csv"
declare -A ESPERADAS=([1]=1 [2]=6 [3]=27 [4]=324 [5]=28989)

[ -x ./lake.sh ] || { echo "ERRO: ./lake.sh nao encontrado ou sem permissao (rode na pasta do projeto)."; exit 1; }
[ -x ./docker_stats.sh ] || { echo "ERRO: ./docker_stats.sh nao encontrado ou sem permissao (chmod +x)."; exit 1; }

# --- conferencias iniciais -------------------------------------------------------------
for c in $CONTS; do
  docker ps --format '{{.Names}}' | grep -x "$c" >/dev/null || { echo "ERRO: o conteiner $c nao esta ligado."; exit 1; }
done
if docker ps --format '{{.Names}}' | grep -Ei 'spark|superset' >/dev/null; then
  echo "AVISO: ha conteiner de Spark ou Superset ligado:"
  docker ps --format '{{.Names}}' | grep -Ei 'spark|superset'
  read -r -p "O protocolo pede esses servicos desligados nas medicoes. Continuar mesmo assim? [s/N] " r
  [ "$r" = "s" ] || exit 1
fi

echo "Arquitetura: $NOME | escala: $ESC | consultas: $QUERIES | ciclos: $CICLO_INICIAL a $CICLOS"
echo "Conteineres monitorados: $CONTS"
echo "Registros: $TXT e $CSV | stats: ${PREFIXO}_Q<n>_c<n>_<fria|quente>.csv"
read -r -p "Tecle Enter para comecar (Ctrl+C cancela)... " _
sudo -v || { echo "ERRO: preciso da senha de administrador para limpar o cache (lake.sh frio)."; exit 1; }

[ -f "$CSV" ] || echo "arquitetura,escala,consulta,ciclo,tipo,tempo_ms,recuperado_ms,linhas,situacao,arquivo_stats,observacao" > "$CSV"

# --- funcoes ----------------------------------------------------------------------------
parar_stats() { pkill -f "docker_stats.sh $1" 2>/dev/null || true; sleep 2; }

# le a linha de status do DBeaver e devolve: situacao|tempo_ms|recuperado_ms|linhas|obs
interpretar() {
  python3 -I - "$1" <<'PY'
import re, sys
l = sys.argv[1].strip()
low = l.lower()
if low in ("timeout", "tempo limite"):
    print("timeout||||"); sys.exit()
if low in ("falha", "erro", "falhou"):
    print("falha||||"); sys.exit()
m = re.search(r'([\d.]+)\s+linha\(s\)\s+recuperada\(s\)\s*-\s*([\d.,]+)\s*s\b(?:\s*\(\s*([\d.,]+)\s*s\s+recuperado\s*\))?', l)
if not m:
    print("invalida||||"); sys.exit()
linhas = int(re.sub(r'[.,]', '', m.group(1)))
t = round(float(m.group(2).replace(',', '.')) * 1000)
r = round(float((m.group(3) or '0').replace(',', '.')) * 1000)
obs = "aviso do DBeaver" if "warning" in low else ""
print(f"concluida|{t}|{r}|{linhas}|{obs}")
PY
}

registrar() { # $1 consulta  $2 ciclo  $3 tipo  $4 arquivo_stats  $5 resultado de interpretar()
  IFS='|' read -r sit t rec lin obs <<< "$5"
  echo "$NOME,$ESC,Q$1,$2,$3,$t,$rec,$lin,$sit,$4,$obs" >> "$CSV"
}

executar() { # $1 consulta  $2 ciclo  $3 tipo (fria|quente)
  local q=$1 c=$2 tipo=$3 arq saida linha res
  arq="${PREFIXO}_Q${q}_c${c}_${tipo}.csv"
  if [ -e "$arq" ]; then
    echo "ERRO: $arq ja existe; nao vou sobrescrever. Mova ou apague o arquivo e rode de novo (use QUERIES/CICLO_INICIAL para retomar)."
    exit 1
  fi
  ./docker_stats.sh "$arq" $CONTS >/dev/null 2>&1 &
  echo "   [stats] coletando em $arq"
  while true; do
    read -r -p ">> Execute a Q$q ($tipo, ciclo $c) no DBeaver. Cole a linha de status (ou digite timeout / falha): " linha
    res=$(interpretar "$linha")
    if [ "${res%%|*}" = "invalida" ]; then
      echo "   Nao reconheci a linha. Exemplo: 6 linha(s) recuperada(s) - 1,571s (0,001s recuperado), em ..."; continue
    fi
    break
  done
  parar_stats "$arq"
  IFS='|' read -r sit t rec lin obs <<< "$res"
  if [ "$sit" = "concluida" ] && [ "$lin" != "${ESPERADAS[$q]}" ]; then
    echo "   ATENCAO: a Q$q devolveu $lin linhas, mas o esperado e ${ESPERADAS[$q]}."
    read -r -p "   Registrar assim mesmo? [s/N] (N repete a execucao) " r
    if [ "$r" != "s" ]; then
      rm -f "$arq"; echo "   Execucao descartada. Repita (a coleta sera reiniciada)."; executar "$q" "$c" "$tipo"; return
    fi
    res="$res"; obs="${obs:+$obs; }linhas diferentes do esperado"; res="$sit|$t|$rec|$lin|$obs"
  fi
  registrar "$q" "$c" "$tipo" "$arq" "$res"
  printf '%s\n%s\n\n' "$( [ "$tipo" = fria ] && echo "frio $c" || echo "quente $c" )" "$linha" >> "$TXT"
  echo "   registrado: $sit ${t:+${t} ms}"
}

# --- laco principal ---------------------------------------------------------------------
for q in $QUERIES; do
  printf '\nQ%s\n\n' "$q" >> "$TXT"
  for c in $(seq "$CICLO_INICIAL" "$CICLOS"); do
    echo; echo "=== Q$q, ciclo $c de $CICLOS ==="
    sudo -v
    ./lake.sh frio || { echo "ERRO na partida fria; interrompendo."; exit 1; }
    read -r -p ">> No DBeaver: DESCONECTE e CONECTE a conexao. Depois tecle Enter para iniciar a coleta... " _
    executar "$q" "$c" fria
    executar "$q" "$c" quente
  done
done

echo; echo "Concluido. Confira os arquivos:"
echo "  ./verificar_stats.sh $PREFIXO   (50 arquivos, ordem e sobreposicao)"
echo "  $CSV e $TXT"