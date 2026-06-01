#!/bin/bash

echo "Passo 1/4: Derrubando os contêineres..."
sudo docker compose --profile infra down -v

echo "Passo 2/4: Limpando a porta 9002..."
# O comando lsof -t retorna APENAS o número do ID, facilitando a automação
PID=$(sudo lsof -t -i :9002)

if [ -n "$PID" ]; then
  echo "Processo encontrado (PID: $PID). Matando..."
  sudo kill -9 $PID
  echo "Porta 9002 liberada."
else
  echo "A porta 9002 já estava livre."
fi

echo "Passo 3/4: Subindo a infraestrutura e o Trino..."
sudo docker compose --profile infra up -d

echo "Passo 4/4: Status dos contêineres ativos:"
sudo docker ps

echo "Reinício completo! O Legado está pronto para uso."