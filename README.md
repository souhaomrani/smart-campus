# Smart Campus — Supervision énergétique des bâtiments

M2 RSA — Réseaux : cloud et Internet des objets — Université Paris Cité

**Cas d'usage** : A — Supervision énergétique d'un bâtiment
**Approfondissement** : D — Sécurité réseau (TLS MQTT, contrôle d'accès, isolation des services)
**Groupe G9** : Souha Omrani (projet réalisé seule) · **Graine** : 9473

---

## 1. Description

La plateforme supervise la consommation électrique de trois compteurs répartis dans deux bâtiments (B1, B2).
Les compteurs sont simulés : un jeu de données de 24 h (une mesure toutes les 5 minutes) est rejoué sur un broker
MQTT comme le feraient de vrais capteurs. La plateforme reçoit les messages, les décode et les valide, les enregistre
avec leur horodatage d'origine, les affiche dans un tableau de bord et signale trois situations anormales :

| Situation | Exemple |
|---|---|
| **Dépassement** de consommation | un compteur passe brusquement de 2 500 W à 8 800 W |
| **Absence prolongée** de mesures | un compteur ne publie plus rien pendant plus de 30 min |
| **Valeur impossible** | puissance négative (−500 W) ou hors de toute réalité physique (99 999 W) |

## 2. Architecture

```text
generer_donnees.py → donnees.csv → rejeu ──MQTTS:8883──► Mosquitto ──MQTTS──► Node-RED ──HTTP──► InfluxDB ◄── Grafana
                                    (compte capteur)      (TLS, auth, ACL)     (validation,         (mesures,     (tableau
                                                                                détection,           alertes)      de bord)
                                                          ◄── campus/alertes/… ─ alertes)
```

Schéma détaillé (Mermaid), tableau des services, ports, flux et plan des réseaux : **[docs/architecture.md](docs/architecture.md)**.

| Service | Technologie | Rôle |
|---|---|---|
| Acquisition | Mosquitto 2.0.18 | broker MQTT, uniquement en TLS sur 8883 |
| Traitement | Node-RED 4.0.9 | décodage JSON, validation, détection, écriture en base, publication des alertes |
| Stockage | InfluxDB 2.7.11 | base de séries temporelles : mesures horodatées et alertes |
| Visualisation | Grafana 11.4.0 | tableau de bord provisionné (7 panneaux) |
| Déploiement | Docker Compose | tous les services conteneurisés, versions fixées |

**Justification des choix**

- **MQTT + Mosquitto** : protocole léger publish/subscribe conçu pour l'IoT ; Mosquitto gère nativement TLS,
  l'authentification par mot de passe et les ACL par sujet, ce qui est le cœur de l'approfondissement D.
- **Node-RED** : les traitements (validation, machine à états des alertes) restent lisibles dans un seul flux
  versionné (`nodered/flows.json`). L'écriture vers InfluxDB passe par le nœud `http request` standard et
  l'API v2 : aucun module complémentaire à installer, donc rien à télécharger au démarrage.
- **InfluxDB 2** : base orientée séries temporelles ; l'horodatage fourni à l'écriture est conservé tel quel
  (horodatage de la mesure, pas de la réception).
- **Grafana** : tableau de bord, source de données et dossier provisionnés depuis des fichiers versionnés :
  rien n'est reconstruit à la main.

## 3. Démarrage

**Prérequis** : Docker Engine 24+ avec le plugin Compose v2, `openssl`, `curl` (machine Linux ou macOS).

```bash
git clone <url-du-depot> smart-campus && cd smart-campus

# 1. Renseigner la graine de l'équipe
cp .env.example .env            # facultatif : demarrer.sh le fait s'il n'existe pas
nano .env                       # GRAINE=<graine donnée par l'enseignant>

# 2. Démarrer toute la plateforme (une commande)
./demarrer.sh

# 3. Rejouer les mesures (24 h de données en ≈ 2 min 30 à la vitesse 600)
./rejouer.sh                    # --nouveau pour regénérer le jeu du jour, --vitesse 0 pour tout envoyer d'un coup
```

`./demarrer.sh` exécute `scripts/init.sh` puis `docker compose up -d --wait`. `init.sh` crée ce qui ne doit
jamais être versionné : le fichier `.env` avec des mots de passe et un jeton aléatoires, l'autorité de
certification et le certificat du broker (`certs/`), le fichier des comptes Mosquitto (`mosquitto/config/passwd`,
mots de passe hachés) et les identifiants MQTT de Node-RED (`nodered/flows_cred.json`).

| Interface | Adresse | Identifiants |
|---|---|---|
| Grafana | http://localhost:3000 | `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` dans `.env` |
| Node-RED | http://localhost:1880 | `NODERED_ADMIN_USER` / `NODERED_ADMIN_PASSWORD` dans `.env` |
| Broker MQTT | `localhost:8883` (TLS) | comptes `MQTT_*` dans `.env`, CA : `certs/ca.crt` |

Arrêter : `docker compose down` · tout effacer (données comprises) : `docker compose down -v`.

**Rejouer depuis l'hôte** (sans conteneur) :

```bash
pip install paho-mqtt==2.1.0
set -a; . ./.env; set +a
python rejeu/rejeu.py --fichier donnees/donnees.csv --hote localhost --port 8883 \
    --cafile certs/ca.crt --utilisateur "$MQTT_CAPTEUR_USER" --mot-de-passe "$MQTT_CAPTEUR_PASSWORD"
```

### Obtention du jeu de données

Le jeu est produit par `rejeu/generer_donnees.py` (fourni par l'enseignant) avec la graine de l'équipe
(`GRAINE` dans `.env`). Le conteneur `rejeu` le génère dans `donnees/donnees.csv` s'il n'existe pas, puis le publie.
Les horodatages couvrent les 24 h précédant la génération : on regénère le jour de la démonstration avec
`./rejouer.sh --nouveau`. Spécification complète : [docs/Specification_des_donnees.md](docs/Specification_des_donnees.md).

## 4. Détection d'anomalies

La détection est faite dans Node-RED (nœud « décoder, valider, détecter »). Elle produit des **alertes
enregistrées** (measurement `alertes` dans InfluxDB, affichées dans Grafana : compteur, journal, annotations
sur les courbes) et **publiées** sur MQTT (`campus/alertes/<type>/<capteur>`).

### 4.1 Horloge de référence

Le rejeu accélère le temps (×600 : 30 minutes de données passent en 3 secondes). Une détection d'absence fondée
sur l'horloge de la machine signalerait une absence beaucoup trop tard, ou à tort dès qu'on met le rejeu en pause.

**Choix : l'horloge des données.** La plateforme maintient `horloge` = l'horodatage le plus récent reçu, tous
compteurs confondus. Un compteur est déclaré muet quand `horloge − dernière mesure du compteur > seuil`. Ce
raisonnement est indépendant de la vitesse de rejeu : le résultat est le même à ×1, ×600 ou ×0.
Un message nettement plus ancien que l'horloge (plus de 2 h) signale un nouveau rejeu : l'état est réinitialisé.

**Limite assumée** : si *tous* les compteurs se taisent en même temps, l'horloge des données s'arrête et
l'absence n'est pas détectée. En production (temps réel), on ajouterait une vérification périodique fondée sur
l'horloge du serveur ; elle n'a pas de sens avec un rejeu accéléré.

### 4.2 Une alerte par situation

Chaque compteur a un petit automate (`depasse`, `muet`, `impossible`). L'alerte n'est émise qu'au **passage**
de l'état normal à l'état anormal ; la fin de la situation (retour sous le seuil, reprise des mesures) est
journalisée et réarme l'alerte. Trois mesures consécutives au-dessus du seuil donnent donc **une** alerte.

### 4.3 Choix des seuils (à partir de nos données)

Les seuils sont dans `nodered/seuils.json` (versionné), produit par `scripts/analyse_seuils.py` :

```bash
python3 scripts/analyse_seuils.py donnees/donnees.csv                         # observer
python3 scripts/analyse_seuils.py donnees/donnees.csv --ecrire nodered/seuils.json
docker compose restart nodered                                               # recharger
```

| Seuil | Démarche | Valeur |
|---|---|---|
| **Absence** | Intervalle médian entre deux mesures d'un compteur : 5 min. Un ou deux messages perdus ne doivent pas alerter ; on retient 6 intervalles. Le plus long trou observé est de 115 min (cpt-b2-01), soit 23 intervalles : très au-dessus du seuil, donc détecté sans ambiguïté. | 30 min |
| **Valeur impossible** | Une puissance négative est physiquement impossible. Côté haut, la valeur la plus élevée observée hors anomalie est de quelques kW ; on fixe une borne physique large (50 kW) pour ne pas confondre une vraie surconsommation avec une erreur de capteur. | < 0 W ou > 50 000 W |
| **Dépassement** | Pour chaque compteur, on trie les valeurs plausibles et on cherche le plus grand saut dans les 10 % les plus hautes. Le fonctionnement normal suit un cycle jour/nuit continu (sauts de quelques dizaines de W) ; une surconsommation forme un groupe séparé par un saut de plusieurs kW. Le seuil est placé au milieu de ce saut. Un seuil **par compteur** est nécessaire : les compteurs n'ont pas le même niveau de consommation. | cpt-b1-01 : 6 085 W<br>cpt-b1-02 : 3 451 W<br>cpt-b2-01 : 7 393 W |

Exemple pour `cpt-b1-01` : maximum normal 4 208 W, puis trois mesures entre 7 963 et 8 093 W, soit un saut de
3 755 W ; le seuil est placé au milieu, à 6 085 W. Pour `cpt-b1-02` et `cpt-b2-01`, aucun saut net n'apparaît : le
seuil vaut le maximum observé + 30 %.

> **Graine utilisée** : 9473, attribuée par l'enseignante au groupe G9. Les valeurs ci-dessus viennent du jeu
> généré le 15 décembre 2026. Le cycle jour / nuit dépend de l'heure de génération : un nouveau jeu donne des
> seuils un peu différents, mais les mêmes anomalies. Pour recalculer : `scripts/analyse_seuils.py … --ecrire
> nodered/seuils.json`, puis `docker compose restart nodered`.

### 4.4 Validation des messages

Un message est rejeté (journal Node-RED « Message rejeté », pas d'écriture en base) s'il n'est pas du JSON, s'il
manque un champ, si l'horodatage n'est pas au format ISO 8601 UTC, si la puissance n'est pas un nombre, ou si le
sujet ne correspond pas au contenu (`campus/<batiment>/energie/<capteur>`). Une valeur impossible n'est pas
enregistrée comme mesure (elle fausserait courbes et moyennes) mais produit une alerte.

## 5. Sécurité

| Exigence | Mise en œuvre |
|---|---|
| Accès anonyme au broker refusé | `allow_anonymous false`, comptes dans `passwd` (mots de passe hachés par `mosquitto_passwd`) |
| Aucun secret dans le dépôt | secrets générés dans `.env` (ignoré par Git) ; `.env.example` ne contient que des emplacements `__GENERER__` |
| Garde-fou | hook `scripts/hooks/pre-commit` (activé par `init.sh`) : refuse tout commit contenant `.env`, une clé, `passwd`, `flows_cred.json` ou une valeur de mot de passe |
| Exposition minimale | seul 8883 est ouvert sur toutes les interfaces ; Grafana et Node-RED sont liés à `127.0.0.1` ; InfluxDB n'a aucun port publié |
| Interfaces protégées | Grafana : pas d'accès anonyme ni d'inscription ; Node-RED : `adminAuth` (identifiants pris dans l'environnement) |
| Moindre privilège des conteneurs | Mosquitto, Node-RED et le rejeu tournent sous l'UID de l'utilisateur hôte, pas root ; configurations montées en lecture seule |

## 6. Approfondissement D — Sécurité réseau

1. **Chiffrement TLS des communications MQTT**
   - autorité de certification locale + certificat du broker (`scripts/gen-certs.sh`, RSA, SHA-256) ;
     le certificat porte les noms `mosquitto` (clients conteneurisés) et `localhost` (clients de l'hôte) ;
   - Mosquitto n'écoute **que** sur 8883 en TLS ≥ 1.2 : il n'existe pas de port en clair ;
   - les clients (rejeu, Node-RED) **vérifient** le certificat du serveur et son nom.
2. **Contrôle d'accès par sujet (ACL)** — `mosquitto/config/acl`

   | Compte | Lecture | Écriture |
   |---|---|---|
   | `capteur` (rejeu) | — | `campus/+/energie/+` |
   | `nodered` | `campus/+/energie/+` | `campus/alertes/#` |
   | `superviseur` | `campus/#` | — |

   Un capteur compromis ne peut ni lire les autres capteurs ni publier de fausses alertes.
3. **Isolation des services** — trois réseaux Docker : `iot` (rejeu, broker, Node-RED), `data` déclaré
   `internal` (Node-RED, InfluxDB, Grafana), `web` (exposition de Grafana). Le broker ne peut pas joindre la base ;
   la base n'a aucune route vers l'extérieur.

**Démonstration** : `scripts/test_securite.sh` (voir § 7) et capture réseau :

```bash
sudo tcpdump -i any -A 'tcp port 8883' | head -50   # pendant ./rejouer.sh : contenu illisible (TLS)
```

Pour la soutenance, comparer avec une capture Wireshark d'une connexion en clair (port 1883 activé
temporairement sur une copie de la configuration) : le JSON des mesures y est lisible, il ne l'est plus sur 8883.

## 7. Tests

| Script | Ce qu'il vérifie |
|---|---|
| `scripts/verifier.sh` | services démarrés ; Node-RED → InfluxDB, Node-RED → Mosquitto, Grafana → InfluxDB ; mesures en base par compteur ; une alerte de chaque type |
| `scripts/test_securite.sh` | port 1883 fermé ; connexions anonyme, mauvais mot de passe, CA inconnue, nom d'hôte non certifié refusées ; ACL ; isolation des réseaux ; InfluxDB non exposée ; Grafana et Node-RED protégés ; aucun secret dans Git ni dans son historique |

**Recette depuis une machine propre** :

```bash
docker compose down -v && rm -rf .env certs mosquitto/config/passwd nodered/flows_cred.json donnees/*.csv
./demarrer.sh && ./rejouer.sh --nouveau && scripts/verifier.sh && scripts/test_securite.sh
```

**Résultats obtenus** (15 décembre 2026, Ubuntu 24.04 dans VMware, Docker 29.10, Compose v5.8, graine 9473) :

| Script | Résultat | Sortie complète |
| --- | --- | --- |
| `scripts/verifier.sh` | 7 OK, 0 KO | [docs/resultats_verifier.txt](docs/resultats_verifier.txt) |
| `scripts/test_securite.sh` | 16 OK, 0 KO | [docs/resultats_test_securite.txt](docs/resultats_test_securite.txt) |

Rejeu : 842 messages publiés en TLS ; en base : 288 (cpt-b1-01), 287 (cpt-b1-02) et 266 (cpt-b2-01) mesures.
La valeur 99 999 W n'est pas enregistrée comme mesure : elle déclenche une alerte.
Alertes détectées, une par situation :

| Type | Compteur | Message |
| --- | --- | --- |
| dépassement | cpt-b1-01 | 8 000,6 W > seuil 6 085 W |
| silence | cpt-b2-01 | aucune mesure pendant 35 min (> 30 min), puis reprise |
| valeur impossible | cpt-b1-02 | 99 999 W (plage admise 0 à 50 000 W) |

L'alerte d'absence est émise 35 min après la dernière mesure : le seuil est strictement supérieur à 30 min et les
mesures arrivent toutes les 5 min, donc la première mesure qui le dépasse est celle de +35 min.

## 8. Choix et limites

- **Horloge des données** pour l'absence de mesures (§ 4.1) ; limite : une panne simultanée de tous les compteurs.
- **Seuils dépendants du jeu de données** : ils sont recalculés par script pour chaque graine, démarche documentée.
- **Jeton InfluxDB unique** : Node-RED et Grafana utilisent le jeton administrateur créé à l'initialisation.
  Amélioration : un jeton en écriture seule sur `campus` pour Node-RED, en lecture seule pour Grafana.
- **CA auto-signée** : adaptée à un campus fermé ; en production, PKI de l'établissement et rotation des certificats.
- **Pas de TLS mutuel** : les clients s'authentifient par mot de passe. Amélioration : `require_certificate true`
  et un certificat par client (identité = CN).
- **Une requête HTTP par message** vers InfluxDB : suffisant ici (≈ 6 messages/s) ; à regrouper (batch) à plus grande échelle.
- **HTTP en clair à l'intérieur du réseau `data`** (Node-RED/Grafana ↔ InfluxDB) : réseau interne isolé ;
  amélioration : TLS sur InfluxDB.

## 9. Répartition du travail

Voir [CONTRIBUTIONS.md](CONTRIBUTIONS.md).

## 10. Sources

- Sujet et ressources du projet : dépôt de l'enseignante (`M2-RSA-Cloud-IoT-2026/Projet`)
- Mosquitto — `mosquitto.conf(5)`, `mosquitto_passwd(1)`, ACL : https://mosquitto.org/man/mosquitto-conf-5.html
- Node-RED — sécurisation de l'éditeur (`adminAuth`), nœuds MQTT et TLS : https://nodered.org/docs/user-guide/runtime/securing-node-red
- InfluxDB 2 — image Docker (`DOCKER_INFLUXDB_INIT_*`), API d'écriture et line protocol : https://docs.influxdata.com/influxdb/v2/
- Grafana — provisioning des sources de données et tableaux de bord : https://grafana.com/docs/grafana/latest/administration/provisioning/
- Docker Compose — réseaux `internal`, `depends_on` avec `condition` : https://docs.docker.com/compose/
- Paho MQTT Python : https://eclipse.dev/paho/files/paho.mqtt.python/html/
