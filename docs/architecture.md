# Architecture — Smart Campus (Cas A : énergie, approfondissement D : sécurité réseau)

## Schéma

```mermaid
flowchart LR
    subgraph hote["Machine hôte"]
        U["Navigateur<br/>(exploitant)"]
    end

    subgraph iot["Réseau iot (bridge)"]
        R["rejeu<br/>python 3.12 + paho-mqtt<br/>compte MQTT : capteur"]
        M["mosquitto 2.0.18<br/>:8883 TLS 1.2+<br/>auth + ACL"]
    end

    subgraph data["Réseau data (internal : pas d'accès externe)"]
        N["Node-RED 4.0.9<br/>décodage · validation<br/>détection · alertes"]
        I[("InfluxDB 2.7.11<br/>bucket campus")]
        G["Grafana 11.4.0<br/>tableau de bord"]
    end

    CSV["donnees.csv<br/>(generer_donnees.py, graine)"] --> R
    R -- "MQTTS 8883<br/>campus/&lt;bat&gt;/energie/&lt;cpt&gt;" --> M
    M -- "MQTTS 8883<br/>abonnement" --> N
    N -- "campus/alertes/…" --> M
    N -- "HTTP 8086<br/>API write (jeton)" --> I
    G -- "HTTP 8086<br/>Flux (jeton)" --> I
    U -- "127.0.0.1:3000" --> G
    U -. "127.0.0.1:1880 (admin)" .-> N
```

Node-RED est le seul service présent sur les deux réseaux (`iot` et `data`) : il fait office de passerelle
entre la partie « objets » et la partie « données ». Le broker ne peut pas joindre la base, et Grafana ne peut
pas joindre le broker. Grafana est aussi rattaché à un troisième réseau, `web`, qui sert seulement à publier
son port vers l'hôte.

## Services

| Service | Rôle | Image (version fixée) | Port interne | Port publié sur l'hôte | Réseaux |
|---|---|---|---|---|---|
| `rejeu` | Génère le jeu de données et le publie comme des capteurs | `python:3.12.8-slim` + `paho-mqtt==2.1.0` | — | — | iot |
| `mosquitto` | Broker MQTT, TLS, authentification, ACL | `eclipse-mosquitto:2.0.18` | 8883 | `8883` | iot |
| `nodered` | Décodage, validation, détection d'anomalies, écriture en base, publication des alertes | `nodered/node-red:4.0.9` | 1880 | `127.0.0.1:1880` | iot, data |
| `influxdb` | Base de séries temporelles (mesures + alertes) | `influxdb:2.7.11` | 8086 | aucun | data |
| `grafana` | Tableau de bord | `grafana/grafana:11.4.0` | 3000 | `127.0.0.1:3000` | data, web |

## Flux de communication

| Source → destination | Protocole | Port | Authentification |
|---|---|---|---|
| rejeu → mosquitto | MQTT sur TLS | 8883 | compte `capteur` (écriture `campus/+/energie/+` seulement) |
| nodered → mosquitto | MQTT sur TLS | 8883 | compte `nodered` (lecture des mesures, écriture `campus/alertes/#`) |
| nodered → influxdb | HTTP (API v2 `/api/v2/write`) | 8086 | jeton InfluxDB |
| grafana → influxdb | HTTP (Flux) | 8086 | jeton InfluxDB |
| navigateur → grafana | HTTP | 3000 (boucle locale) | compte administrateur Grafana |
| navigateur → nodered | HTTP | 1880 (boucle locale) | compte administrateur Node-RED |

## Plan des réseaux

| Réseau Docker | Type | Membres | Rôle |
|---|---|---|---|
| `smart-campus_iot` | bridge | rejeu, mosquitto, nodered | trafic MQTT ; seul port publié : 8883 |
| `smart-campus_data` | bridge **internal** | nodered, influxdb, grafana | trafic de données ; pas de route vers l'extérieur |
| `smart-campus_web` | bridge | grafana | publication de l'interface Grafana vers l'hôte |

## Modèle de données (InfluxDB, bucket `campus`)

| Measurement | Tags | Champs | Horodatage |
|---|---|---|---|
| `energie` | `capteur`, `batiment` | `puissance_w` (float) | instant de la mesure (champ `horodatage` du message) |
| `alertes` | `type` (`depassement`, `silence`, `valeur_impossible`), `capteur`, `batiment` | `message` (string), `valeur` (float) | instant de la mesure qui a déclenché l'alerte |
