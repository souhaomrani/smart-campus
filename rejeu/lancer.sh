#!/bin/sh
# Génère le jeu de données du jour (si besoin) puis le rejoue.
set -eu
FICHIER=/donnees/donnees.csv
if [ ! -f "$FICHIER" ] || [ "${REGENERER:-0}" = "1" ]; then
    python generer_donnees.py --cas energie --graine "$GRAINE" --sortie "$FICHIER"
fi
exec python rejeu.py --fichier "$FICHIER" --hote mosquitto --port 8883 \
    --cafile /certs/ca.crt --utilisateur "$MQTT_USER" --mot-de-passe "$MQTT_PASSWORD" \
    --vitesse "${VITESSE:-600}"
