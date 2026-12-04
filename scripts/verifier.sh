#!/bin/sh
# Recette de bout en bout (E2, E3, E4) : services démarrés, communications, données, alertes.
# À lancer après ./demarrer.sh puis ./rejouer.sh
set -u
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a

ok=0; ko=0
verifier() {  # verifier "description" commande...
    desc="$1"; shift
    if sortie=$("$@" 2>&1); then
        ok=$((ok + 1)); printf "  [OK] %s\n" "$desc"
    else
        ko=$((ko + 1)); printf "  [KO] %s\n%s\n" "$desc" "$(echo "$sortie" | tail -3 | sed 's/^/       /')"
    fi
}
requete() {  # requête Flux exécutée dans le conteneur InfluxDB
    docker compose exec -T influxdb influx query --raw "$1"
}

echo "== Services =="
docker compose ps --format "table {{.Service}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"

echo; echo "== Communications entre services =="
verifier "Node-RED → InfluxDB (réseau data)" \
    docker compose exec -T nodered node -e "fetch('http://influxdb:8086/health').then(r=>r.json()).then(j=>{console.log(j.status);process.exit(j.status==='pass'?0:1)}).catch(()=>process.exit(1))"
verifier "Node-RED → Mosquitto (TLS, compte nodered)" \
    sh -c "docker compose logs mosquitto | grep -q 'as nodered.*u.nodered'"
verifier "Grafana → InfluxDB (santé de la source de données)" \
    sh -c "curl -fsS -u '$GRAFANA_ADMIN_USER:$GRAFANA_ADMIN_PASSWORD' http://127.0.0.1:3000/api/datasources/uid/influxdb-campus/health | grep -q '\"status\":\"OK\"'"

echo; echo "== Données (E3) =="
requete 'from(bucket:"campus") |> range(start: -72h) |> filter(fn:(r) => r._measurement == "energie") |> group(columns:["capteur"]) |> count() |> keep(columns:["capteur","_value"])' \
    | grep -E 'cpt-' | sed 's/^/  /'
verifier "au moins deux compteurs présents dans la base" \
    sh -c "docker compose exec -T influxdb influx query --raw 'from(bucket:\"campus\") |> range(start:-72h) |> filter(fn:(r)=>r._measurement==\"energie\") |> group(columns:[\"capteur\"]) |> count()' | grep -c 'cpt-' | awk '{exit !(\$1>=2)}'"

echo; echo "== Alertes (E4) =="
requete 'from(bucket:"campus") |> range(start: -72h) |> filter(fn:(r) => r._measurement == "alertes" and r._field == "message") |> group() |> keep(columns:["_time","type","capteur","_value"])' \
    | grep -E '^,' | sed 's/^/  /'
for t in silence depassement valeur_impossible; do
    verifier "une alerte « $t » enregistrée" \
        sh -c "docker compose exec -T influxdb influx query --raw 'from(bucket:\"campus\") |> range(start:-72h) |> filter(fn:(r)=>r._measurement==\"alertes\" and r.type==\"$t\")' | grep -q '$t'"
done

echo; echo "Résultat : $ok OK, $ko KO"
[ "$ko" -eq 0 ]
