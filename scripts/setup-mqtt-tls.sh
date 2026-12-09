#!/usr/bin/env bash
# Encrypted MQTT for sensors that reach the server over the internet (server off-site).
# Run from /opt/archmon:   scripts/setup-mqtt-tls.sh <address the sensors use: public IP or DNS name>
# Creates the server key (RSA 2048; Tasmota accepts only RSA by default) and a 10-year certificate in
# mosquitto/tls/, turns on Mosquitto's encrypted listener on port 8883, and saves the key's Tasmota fingerprint.
# Idempotent: an existing key is kept, because every sensor is locked to it. Rerun after a restore from backup.
set -euo pipefail
cd "$(dirname "$0")/.."
HOST="${1:?usage: setup-mqtt-tls.sh <public IP or DNS name of this server>}"
MQ=eclipse-mosquitto:2.0.22
if docker compose version >/dev/null 2>&1; then DC="docker compose"; else DC="docker-compose"; fi

# 1. Server key and certificate (private: mode 600, backed up by scripts/backup.sh)
(umask 077; mkdir -p mosquitto/tls)
if [ ! -s mosquitto/tls/server.key ]; then
  (umask 077; openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes -subj "/CN=archmon-mqtt" \
    -keyout mosquitto/tls/server.key -out mosquitto/tls/server.crt 2>/dev/null)
  echo "Created a new server key in mosquitto/tls/."
fi

# 2. Fingerprint that sensors pin (scripts/tasmota_fingerprint.py; Python on the host or in Docker)
E=$(openssl x509 -in mosquitto/tls/server.crt -noout -text | sed -n 's/.*Exponent: \([0-9]*\).*/\1/p')
MOD=$(openssl x509 -in mosquitto/tls/server.crt -noout -modulus)
if command -v python3 >/dev/null 2>&1; then
  FP=$(echo "$MOD" | python3 scripts/tasmota_fingerprint.py "$E")
else
  FP=$(echo "$MOD" | docker run --rm -i -v "$PWD/scripts:/s:ro" python:3.12.7-slim-bookworm python /s/tasmota_fingerprint.py "$E")
fi
echo "$FP" > mosquitto/tls/fingerprint.txt

# 3. Copy for the container (mosquitto runs as uid 1883) and the listener config
mkdir -p mosquitto/config/certs
docker run --rm -v "$PWD/mosquitto:/m" $MQ sh -c \
  'cp /m/tls/server.key /m/tls/server.crt /m/config/certs/ && chown 1883:1883 /m/config/certs/server.* && chmod 600 /m/config/certs/server.*'
cat > mosquitto/config/conf.d/tls.conf <<'CONF'
# Written by scripts/setup-mqtt-tls.sh: encrypted listener for sensors over the internet.
# Same logins and ACL as port 1883.
listener 8883
certfile /mosquitto/config/certs/server.crt
keyfile /mosquitto/config/certs/server.key
CONF
chmod 644 mosquitto/config/conf.d/tls.conf

# 4. Address the sensors use, for scripts/sensor-tls.sh
if grep -q '^MQTT_PUBLIC_HOST=' .env; then sed -i "s|^MQTT_PUBLIC_HOST=.*|MQTT_PUBLIC_HOST=$HOST|" .env
else echo "MQTT_PUBLIC_HOST=$HOST" >> .env; fi

# 5. Restart Mosquitto and check the listener
$DC up -d mosquitto >/dev/null
docker restart archmon-mosquitto >/dev/null
for i in $(seq 1 10); do
  if echo | timeout 5 openssl s_client -connect 127.0.0.1:8883 >/dev/null 2>&1; then OK=1; break; fi
  sleep 1
done
[ "${OK:-}" = 1 ] || { echo "Mosquitto is not answering on 8883; see: docker logs archmon-mosquitto" >&2; exit 1; }
echo "Encrypted MQTT is on: $HOST:8883"
echo "Server key fingerprint: $FP"
echo "Next, for each sensor: scripts/sensor-tls.sh <sensor_id>"
