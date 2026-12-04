# Arquitetura de duas camadas local (MinIO + Spark + PostgreSQL)

Ambiente da **arquitetura de duas camadas** (*Data Lake* + *Data Warehouse*) do TCC que a compara com um *Lakehouse* de código aberto, usando os microdados do ENEM 2023 (3.933.955 registros). Neste repositório, as camadas Landing, Bronze, Silver e Gold ficam no MinIO, em Parquet, e o Gold (49 tabelas: 1 fato e 48 dimensões) é **copiado por JDBC para o PostgreSQL**, que atua como *Data Warehouse* e responde às consultas.

O ambiente do *Lakehouse* está no repositório [lakehouse_main_Local](https://github.com/gustavodovale/lakehouse_main_Local).

## Ferramentas

| Ferramenta | Versão | Papel |
|---|---|---|
| MinIO | `RELEASE.2025-09-07T16-13-09Z` (imagem fixada por *digest*) | *Data Lake*: armazenamento de objetos compatível com S3 (*buckets* `landing`, `bronze`, `silver`, `gold`) |
| MinIO Client (`mc`) | `RELEASE.2025-08-13T08-35-41Z` | Cria os *buckets* na subida do ambiente |
| Apache Spark (PySpark) | 3.5.3 (Java 17, Python 3.12) | ETL em notebooks Jupyter (Landing, Bronze, Silver e Gold) e cópia do Gold ao PostgreSQL por JDBC |
| PostgreSQL | 15.17 (`postgres:15.17-alpine`) | *Data Warehouse*: recebe a cópia do Gold e executa as consultas |
| Apache Superset | 3.1.1 | Visualização (só para explorar; fica desligado nas medições) |
| DBeaver | 25.3.3 (driver JDBC do PostgreSQL 42.7.2) | Cliente usado para executar as consultas medidas |

O Spark grava no PostgreSQL com o driver JDBC 42.6.0.

> **Aviso sobre o MinIO:** o repositório da edição comunitária do MinIO foi arquivado em abril de 2026. A versão usada aqui é anterior e funcionou sem problemas, mas, para reproduzir o experimento, pode-se usar outro armazenamento compatível com S3 sem mudar o restante da pilha.

## Requisitos

- Docker e Docker Compose (testado com WSL2 no Windows 11).
- Memória do WSL2 de **8 GB** e 8 processadores lógicos, com *swap* desligado (`.wslconfig`). Spark e PostgreSQL juntos passam desse limite; por isso o ambiente roda em duas fases separadas (ETL e consulta).
- `envsubst` (pacote `gettext`) e `lsof` (usado pelo `lake.sh` para avisar de portas ocupadas).

## Serviços, perfis e limites

| Serviço (contêiner) | Perfil | Limites | Portas no host |
|---|---|---|---|
| `minio-legado` (`minio-storage-legado`) | `infra` | 2 CPUs, 1,5 GiB | 9020 (API S3), 9002 (console) |
| `minio-init-legado` | `infra` | — | — |
| `postgres-dw-legado` | `infra` | 4 CPUs, 5 GiB | 5437 |
| `spark` | `etl` | 4 CPUs, 5 GiB | 8888 (Jupyter), 4050 (Spark UI) |
| `superset` | `bi` | — | 8088 |

Parâmetros do PostgreSQL (DW): `shared_buffers` de 1 GB, `work_mem` de 64 MB e `max_parallel_workers_per_gather` igual a 4. Os demais estão no `docker-compose.yml`.

## Fases do experimento

O ambiente roda em duas fases, controladas pelo `lake.sh`:

- **ETL** (`./lake.sh etl`): MinIO, PostgreSQL e Spark. O Superset fica desligado.
- **Consulta** (`./lake.sh consulta`): MinIO e PostgreSQL. Spark e Superset ficam desligados.

Nas medições de consulta, use **somente** `./lake.sh consulta`.

## Estrutura de pastas

```
.
├── docker-compose.yml           # serviços, perfis e limites de recursos
├── Dockerfile.spark             # Spark + Jupyter Lab + JARs do S3A e do PostgreSQL
├── Dockerfile.superset          # Superset com o driver do PostgreSQL
├── lake.sh                      # controla as fases (etl, consulta, frio, limpar...)
├── .env.example                 # modelo das variáveis de ambiente
├── spark/spark-defaults.conf.template
├── notebooks/
│   ├── comandos/Schema_Star.ipynb   # ETL completo (Landing -> Bronze -> Silver -> Gold -> PostgreSQL)
│   └── data/                        # CSV do ENEM (não versionado) e replicar_csv.sh
└── jars/                        # JARs baixados (não versionado)
```

Não vão para o Git: `.env`, `jars/`, `spark/spark-defaults.conf` e os CSV em `notebooks/data/`.

## Passo a passo

### 1. Variáveis de ambiente

```sh
cp .env.example .env
```

Preencha o `.env` com usuário e senha **próprios** (MinIO, PostgreSQL e as chaves `AWS_*`, que devem ser iguais às do MinIO), o nome do banco e a região (por exemplo `us-east-1`). Nunca coloque senhas no `docker-compose.yml`, nos notebooks ou neste README.

Gere o arquivo de configuração do Spark a partir do modelo:

```sh
set -a; source .env; set +a
envsubst < spark/spark-defaults.conf.template > spark/spark-defaults.conf
```

### 2. JARs do Spark

Baixe os JARs na pasta `jars/` (o `Dockerfile.spark` os copia para a imagem). Esta arquitetura não usa o Iceberg:

```sh
mkdir -p jars
wget -P jars/ https://repo1.maven.org/maven2/com/amazonaws/aws-java-sdk-bundle/1.12.262/aws-java-sdk-bundle-1.12.262.jar
wget -P jars/ https://repo1.maven.org/maven2/org/apache/hadoop/hadoop-aws/3.3.4/hadoop-aws-3.3.4.jar
wget -P jars/ https://repo1.maven.org/maven2/org/postgresql/postgresql/42.6.0/postgresql-42.6.0.jar
```

### 3. Dados do ENEM

Baixe os microdados do ENEM 2023 no portal do INEP e coloque o arquivo em `notebooks/data/MICRODADOS_ENEM_2023.csv`.

O experimento usa duas escalas: **1x** (o arquivo original) e **2x**. Para gerar a 2x, use o script de replicação. A primeira cópia mantém os `nu_inscricao` originais e as demais recebem o número da cópia como prefixo, então não há identificadores repetidos:

```sh
cd notebooks/data
./replicar_csv.sh MICRODADOS_ENEM_2023.csv 2 MICRODADOS_ENEM_2023_2x.csv
```

Use o mesmo CSV nos dois repositórios, para que as duas arquiteturas processem exatamente os mesmos dados.

### 4. ETL (fase 1)

```sh
./lake.sh etl
```

Abra o Jupyter em http://localhost:8888 (só para uso local), abra `notebooks/comandos/Schema_Star.ipynb` e execute as células em ordem:

1. Envio do CSV para a Landing (`s3a://landing`)
2. Conversão da Landing para a Bronze (Parquet)
3. Dimensões derivadas da Bronze e dimensões estáticas
4. Tratamento da Silver (`tp_sexo`: M = 0, F = 1)
5. Criação da tabela fato no Gold (Parquet no MinIO)
6. **Cópia do Gold para o PostgreSQL por JDBC** (49 tabelas)
7. **Criação da chave primária da fato no PostgreSQL** (`nu_inscricao`)

As etapas 6 e 7 só existem nesta arquitetura: são o custo da cópia relacional medido no TCC (8 etapas, contra 6 no *Lakehouse*).

Ao final, o PostgreSQL deve ter 49 tabelas, e a fato, 3.933.955 linhas na escala 1x e 7.867.910 na escala 2x.

### 5. Consulta (fase 2)

```sh
./lake.sh consulta
```

- Cliente SQL (DBeaver): driver PostgreSQL, host `localhost`, porta `5437`, banco e usuário do `.env`
- Console do MinIO: http://localhost:9002 (não deixe aberto durante as medições)

Depois de cada carga e antes das consultas, colete as estatísticas (`ANALYZE`) e confira os dados:

```sql
ANALYZE;
SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public';   -- 49 tabelas
SELECT count(*) FROM fato_2023;                                                 -- 3.933.955 x escala
SELECT sum(pg_total_relation_size(quote_ident(table_name)))                     -- espaço da cópia (tabelas + índice)
FROM information_schema.tables WHERE table_schema = 'public';
```

Nas medições, cada consulta é executada em 5 ciclos, cada um com uma execução fria (depois de `./lake.sh frio`) e uma execução quente, em seguida.

### 6. Superset (opcional, só para visualizar)

```sh
./lake.sh superset
```

Acesse http://localhost:8088. **Altere a senha do administrador logo no primeiro acesso** e não use credenciais padrão fora do seu computador. Para conectar ao PostgreSQL, use o nome do serviço (`postgres-dw-legado`), a porta interna `5432` e o banco e o usuário do `.env`.

Desligue o Superset antes de medir: `./lake.sh consulta`.

## Comandos do `lake.sh`

| Comando | O que faz |
|---|---|
| `./lake.sh etl` | Fase 1: MinIO + PostgreSQL + Spark (sem Superset) |
| `./lake.sh consulta` | Fase 2: MinIO + PostgreSQL (sem Spark e Superset) |
| `./lake.sh superset` | Acrescenta o Superset (só para visualizar) |
| `./lake.sh frio` | Partida fria: reinicia o PostgreSQL e limpa o cache do sistema |
| `./lake.sh reiniciar [etl\|consulta]` | Derruba tudo **sem apagar dados** e sobe a fase pedida |
| `./lake.sh limpar` | **Apaga os dados** (volumes) e sobe a fase ETL do zero; pede confirmação |
| `./lake.sh subir` | Sobe todos os serviços (só para desenvolvimento) |
| `./lake.sh derrubar` | Derruba todos os serviços, sem apagar dados |
| `./lake.sh status` | Mostra os contêineres ativos |

O `lake.sh` impede que este ambiente suba junto com o do *Lakehouse* (lista `OUTRO_AMBIENTE` no início do script) e avisa quando uma porta está ocupada fora do Docker. Os dois repositórios usam algumas portas iguais (8888, 4050, 8088 e 9002), então rode `./lake.sh derrubar` em um antes de subir o outro.

## Verificar o tamanho do Gold no MinIO

O console do MinIO atualiza o tamanho e a contagem de objetos de forma tardia depois de uma carga grande. Para o tamanho do *bucket*, use o cliente `mc`:

```sh
docker run --rm --network container:minio-storage-legado --entrypoint /bin/sh minio/mc -c \
  "mc alias set local http://localhost:9000 \$USUARIO \$SENHA >/dev/null && mc du --recursive local/gold"
```

(substitua `$USUARIO` e `$SENHA` pelos valores do `.env`, sem salvá-los em arquivos versionados.)

## Apagar o ambiente

```sh
./lake.sh derrubar                          # derruba os serviços, mantém os dados
docker compose --profile infra --profile etl --profile bi down -v   # derruba e APAGA os dados
```

Os dados ficam em volumes do Docker (`minio_legado_data`, `postgres_legado_data`) e o CSV em `notebooks/data/`. Para liberar espaço de imagens sem uso: `docker image prune -a`.