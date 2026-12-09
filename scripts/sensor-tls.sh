#!/usr/bin/env bash
# Switch a Tasmota sensor (ESP32 build) to encrypted MQTT: port 8883, locked to this server's key.
# Needs scripts/setup-mqtt-tls.sh first. Run from /opt/archmon:
#   scripts/sensor-tls.sh <sensor_id>           prints a command to paste into a new sensor's web console
#                                               (Tools > Console), e.g. bldga-f1-vault-01
#   scripts/sensor-tls.sh --send <full topic>   sends it over MQTT to a sensor that is connected now on 1883,
#                                               e.g. bldga-f1-vault-01_A1B2C3
# The sensor restarts and reconnects on 8883. It then refuses any server without this key.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
if [ ! -s mosquitto/tls/fingerprint.txt ] || [ -z "${MQTT_PUBLIC_HOST:-}" ]; then
  echo "Run scripts/setup-mqtt-tls.sh <public address> first." >&2; exit 1
fi
FP=$(cat mosquitto/tls/fingerprint.txt)
# Fingerprint and TLS settings first; the MQTT host/port changes restart the sensor.
CMD="MqttFingerprint1 $FP; MqttFingerprint2 $FP; SetOption132 1; MqttUser sensor; MqttPassword $MQTT_SENSOR_PASSWORD; SetOption103 1; MqttPort 8883; MqttHost $MQTT_PUBLIC_HOST"
if [ "${1:-}" = "--send" ]; then
  T="${2:?usage: sensor-tls.sh --send <full topic>}"
  docker exec archmon-mosquitto mosquitto_pub -u admin -P "$MQTT_ADMIN_PASSWORD" -t "cmnd/$T/Backlog" -m "$CMD"
  echo "Sent to $T. Within a minute it should reconnect on 8883; check: docker logs --since 2m archmon-mosquitto"
else
  ID="${1:?usage: sensor-tls.sh <sensor_id> | --send <full topic>}"
  echo "Paste this line into the sensor's web console (Tools > Console). It contains the sensor password."
  echo
  echo "Backlog Topic ${ID}_%06X; $CMD"
fi
