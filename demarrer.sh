#!/bin/sh
# Démarre toute la plateforme en une commande, sur une machine disposant de Docker.
set -eu
cd "$(dirname "$0")"
sh scripts/init.sh
docker compose up -d --wait
echo
echo "Plateforme démarrée :"
echo "  Grafana  : http://localhost:3000  (identifiants : GRAFANA_ADMIN_* dans .env)"
echo "  Node-RED : http://localhost:1880  (identifiants : NODERED_ADMIN_* dans .env)"
echo "  MQTT/TLS : localhost:8883"
echo "Rejouer les mesures : ./rejouer.sh"
