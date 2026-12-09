#!/usr/bin/env python3
"""Tasmota MQTT TLS fingerprint (v2) of an RSA public key, for MqttFingerprint.

Tasmota hashes the public key, not the certificate: SHA-1 over "ssh-rsa", the exponent and the modulus, each
prefixed with its 4-byte big-endian length (lib_ssl WiFiClientSecureLightBearSSL.cpp). Renewing the certificate
with the same key keeps the fingerprint.

Usage: openssl x509 -in server.crt -noout -modulus | python3 tasmota_fingerprint.py [exponent, default 65537]
"""
import hashlib
import sys


def field(b: bytes) -> bytes:
    return len(b).to_bytes(4, "big") + b


def unsigned(i: int) -> bytes:
    return i.to_bytes((i.bit_length() + 7) // 8, "big")


modulus = int(sys.stdin.read().strip().split("=", 1)[-1], 16)
exponent = int(sys.argv[1]) if len(sys.argv) > 1 else 65537
digest = hashlib.sha1(field(b"ssh-rsa") + field(unsigned(exponent)) + field(unsigned(modulus))).hexdigest().upper()
print(" ".join(digest[i:i + 2] for i in range(0, 40, 2)))
