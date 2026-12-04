#!/bin/sh
# Crée une autorité de certification (CA) locale et le certificat TLS du broker Mosquitto.
# Les fichiers produits (certs/) sont exclus du dépôt : ils sont recréés sur chaque machine.
# Usage : scripts/gen-certs.sh [--force]
set -eu
cd "$(dirname "$0")/.."

if [ -f certs/ca.crt ] && [ "${1:-}" != "--force" ]; then
    echo "certs/ existe déjà (relancer avec --force pour régénérer)"
    exit 0
fi
command -v openssl >/dev/null 2>&1 || { echo "openssl est requis (ex. : sudo apt install openssl)"; exit 1; }

mkdir -p certs
cd certs

# 1. Autorité de certification
openssl req -x509 -new -nodes -newkey rsa:3072 -sha256 -days 365 \
    -keyout ca.key -out ca.crt -subj "/O=Smart Campus/CN=Smart Campus CA" 2>/dev/null

# 2. Certificat du broker : le nom « mosquitto » est celui que les conteneurs utilisent,
#    « localhost » celui qu'utilise un client lancé sur la machine hôte.
openssl req -new -nodes -newkey rsa:2048 -sha256 \
    -keyout server.key -out server.csr -subj "/O=Smart Campus/CN=mosquitto" 2>/dev/null
cat > server.ext <<EOT
subjectAltName=DNS:mosquitto,DNS:localhost,IP:127.0.0.1
extendedKeyUsage=serverAuth
keyUsage=digitalSignature,keyEncipherment
EOT
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out server.crt -days 365 -sha256 -extfile server.ext 2>/dev/null
rm -f server.csr server.ext ca.srl

chmod 600 ca.key server.key
chmod 644 ca.crt server.crt

openssl verify -CAfile ca.crt server.crt
openssl x509 -in server.crt -noout -subject -enddate
