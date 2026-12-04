#!/bin/sh
# Démonstration de l'approfondissement D (sécurité réseau) et des exigences E5.
# Chaque test affiche [OK] quand le comportement observé est celui attendu.
set -u
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a

CA=/mosquitto/certs/ca.crt
ok=0; ko=0
res() { if [ "$1" = 0 ]; then ok=$((ok + 1)); echo "  [OK] $2"; else ko=$((ko + 1)); echo "  [KO] $2"; fi; }
# Exécute un client MQTT dans le conteneur du broker (les clients mosquitto y sont installés).
mq() { docker compose exec -T mosquitto "$@"; }
doit_echouer() { desc="$1"; shift; sortie=$("$@" 2>&1); c=$?; echo "       → $(echo "$sortie" | head -1)"; [ $c -ne 0 ] && res 0 "$desc" || res 1 "$desc"; }
doit_reussir() { desc="$1"; shift; sortie=$("$@" 2>&1); c=$?; [ $c -eq 0 ] && res 0 "$desc" || { echo "       → $sortie"; res 1 "$desc"; }; }

echo "== 1. Chiffrement et authentification du broker =="
doit_echouer "port 1883 (MQTT en clair) fermé" \
    mq mosquitto_sub -h mosquitto -p 1883 -t '#' -C 1 -W 3
doit_echouer "connexion TLS anonyme refusée" \
    mq mosquitto_sub -h mosquitto -p 8883 --cafile $CA -t '#' -C 1 -W 3
doit_echouer "mauvais mot de passe refusé" \
    mq mosquitto_sub -h mosquitto -p 8883 --cafile $CA -u "$MQTT_CAPTEUR_USER" -P mauvais -t '#' -C 1 -W 3
doit_echouer "client qui ne fait pas confiance à notre CA : certificat rejeté" \
    mq mosquitto_sub -h mosquitto -p 8883 --capath /etc/ssl/certs -u "$MQTT_SUPERVISEUR_USER" -P "$MQTT_SUPERVISEUR_PASSWORD" -t '#' -C 1 -W 3
doit_echouer "nom d'hôte absent du certificat refusé (vérification du nom)" \
    sh -c "docker compose exec -T mosquitto sh -c 'mosquitto_sub -h \$(hostname -i | cut -d\" \" -f1) -p 8883 --cafile $CA -u $MQTT_SUPERVISEUR_USER -P $MQTT_SUPERVISEUR_PASSWORD -t x -C 1 -W 3'"

echo; echo "== 2. Contrôle d'accès par sujet (ACL) =="
# abonné « superviseur » sur un sujet de test, puis publication par un autre compte
recu() {  # recu <utilisateur> <mot_de_passe> <sujet> : 0 si superviseur reçoit le message
    mq sh -c "mosquitto_sub -h mosquitto -p 8883 --cafile $CA -u '$MQTT_SUPERVISEUR_USER' -P '$MQTT_SUPERVISEUR_PASSWORD' -t '$3' -C 1 -W 4 >/dev/null &
              pid=\$!; sleep 1
              mosquitto_pub -h mosquitto -p 8883 --cafile $CA -u '$1' -P '$2' -t '$3' -m test-acl -q 1
              wait \$pid"
}
recu "$MQTT_NODERED_USER" "$MQTT_NODERED_PASSWORD" campus/alertes/test-acl;   res $? "nodered peut publier sur campus/alertes/#"
recu "$MQTT_CAPTEUR_USER" "$MQTT_CAPTEUR_PASSWORD" campus/alertes/test-acl;   [ $? -ne 0 ]; res $? "capteur NE peut PAS publier de fausse alerte (message non distribué)"
recu "$MQTT_SUPERVISEUR_USER" "$MQTT_SUPERVISEUR_PASSWORD" campus/b9/energie/faux; [ $? -ne 0 ]; res $? "superviseur (lecture seule) NE peut PAS injecter de mesure"

echo; echo "== 3. Isolation des réseaux Docker =="
doit_echouer "le broker ne voit pas InfluxDB (réseaux iot / data séparés)" \
    mq wget -q -T 2 -O /dev/null http://influxdb:8086/health
doit_echouer "Grafana ne voit pas le broker" \
    docker compose exec -T grafana wget -q -T 2 -O /dev/null http://mosquitto:8883
doit_echouer "InfluxDB n'est pas exposée sur l'hôte (port 8086)" \
    curl -sS -m 2 http://127.0.0.1:8086/health
doit_echouer "le réseau data est interne : InfluxDB n'a pas accès à Internet" \
    docker compose exec -T influxdb sh -c 'curl -sS -m 3 https://example.com >/dev/null'

echo; echo "== 4. Accès aux interfaces =="
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/api/dashboards/uid/smart-campus-energie)
echo "       → Grafana sans identifiants : HTTP $code"; [ "$code" = 401 ]; res $? "Grafana refuse l'accès anonyme"
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:1880/flows)
echo "       → Node-RED /flows sans jeton : HTTP $code"; [ "$code" = 401 ]; res $? "l'éditeur Node-RED exige une authentification"

echo; echo "== 5. Secrets hors du dépôt =="
if [ -d .git ]; then
    suivis=$(git ls-files | grep -E '(^|/)\.env$|\.key$|(^|/)passwd$|flows_cred\.json|^certs/' || true)
    [ -z "$suivis" ]; res $? "aucun fichier secret suivi par Git ${suivis:+($suivis)}"
    trouve=0
    for v in $(grep -E '^[A-Z_]*(PASSWORD|TOKEN)=' .env | cut -d= -f2-); do
        git log --all -p | grep -qF -- "$v" && trouve=1
    done
    [ $trouve -eq 0 ]; res $? "aucun mot de passe de .env dans l'historique Git"
else
    echo "  (pas de dépôt Git ici : tests ignorés)"
fi

echo; echo "Résultat : $ok OK, $ko KO"
[ "$ko" -eq 0 ]
