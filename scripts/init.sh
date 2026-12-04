#!/bin/sh
# Prépare tout ce qui ne doit PAS être dans le dépôt : .env (secrets aléatoires), certificats TLS,
# fichier de mots de passe Mosquitto, identifiants MQTT de Node-RED.
# Idempotent : ce qui existe déjà est conservé.
set -eu
cd "$(dirname "$0")/.."
MOSQUITTO_IMAGE=eclipse-mosquitto:2.0.18

aleatoire() { openssl rand -hex 20; }

# 1. Fichier .env ---------------------------------------------------------------
if [ ! -f .env ]; then
    echo "→ création de .env (mots de passe et jeton aléatoires)"
    umask 077
    while IFS= read -r ligne; do
        case "$ligne" in
            *=__GENERER__) echo "${ligne%__GENERER__}$(aleatoire)" ;;
            HOST_UID=*)    echo "HOST_UID=$(id -u)" ;;
            HOST_GID=*)    echo "HOST_GID=$(id -g)" ;;
            *)             echo "$ligne" ;;
        esac
    done < .env.example > .env
    umask 022
else
    echo "→ .env existe déjà : conservé"
fi
set -a; . ./.env; set +a

if [ "${GRAINE:-0}" = "0" ]; then
    echo "!! GRAINE=0 dans .env : remplacez-la par la graine donnée par l'enseignant"
fi

# 2. Certificats TLS -------------------------------------------------------------
sh scripts/gen-certs.sh

# 3. Comptes MQTT (mosquitto_passwd stocke des empreintes, jamais les mots de passe) -------
if [ ! -f mosquitto/config/passwd ]; then
    echo "→ création des comptes MQTT : $MQTT_CAPTEUR_USER, $MQTT_NODERED_USER, $MQTT_SUPERVISEUR_USER"
    : > mosquitto/config/passwd
    chmod 600 mosquitto/config/passwd
    docker run --rm -u "$(id -u):$(id -g)" -v "$PWD/mosquitto/config:/cfg" $MOSQUITTO_IMAGE sh -c '
        mosquitto_passwd -b /cfg/passwd "$1" "$2" &&
        mosquitto_passwd -b /cfg/passwd "$3" "$4" &&
        mosquitto_passwd -b /cfg/passwd "$5" "$6"' sh \
        "$MQTT_CAPTEUR_USER" "$MQTT_CAPTEUR_PASSWORD" \
        "$MQTT_NODERED_USER" "$MQTT_NODERED_PASSWORD" \
        "$MQTT_SUPERVISEUR_USER" "$MQTT_SUPERVISEUR_PASSWORD"
else
    echo "→ mosquitto/config/passwd existe déjà : conservé"
fi

# 4. Identifiants MQTT de Node-RED (nœud « Mosquitto (TLS 8883) ») -------------------------
if [ ! -f nodered/flows_cred.json ]; then
    echo "→ création de nodered/flows_cred.json"
    umask 077
    printf '{\n    "b0000000000000mq": {\n        "user": "%s",\n        "password": "%s"\n    }\n}\n' \
        "$MQTT_NODERED_USER" "$MQTT_NODERED_PASSWORD" > nodered/flows_cred.json
    umask 022
fi

mkdir -p donnees

# 5. Garde-fou Git : refuse de committer un secret ----------------------------------------
if [ -d .git ]; then
    git config core.hooksPath scripts/hooks
fi

echo "Initialisation terminée."
