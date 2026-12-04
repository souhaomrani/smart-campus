#!/bin/sh
# Génère le jeu de données (graine de .env) et le rejoue sur le broker, en TLS et authentifié.
# Options : --nouveau  regénère donnees/donnees.csv (horodatages des dernières 24 h)
#           --vitesse N facteur d'accélération (défaut : VITESSE de .env)
set -eu
cd "$(dirname "$0")"
REGENERER=0
while [ $# -gt 0 ]; do
    case "$1" in
        --nouveau) REGENERER=1 ;;
        --vitesse) VITESSE="$2"; shift ;;
    esac
    shift
done
export REGENERER ${VITESSE:+VITESSE}
docker compose --profile rejeu run --rm --build rejeu
