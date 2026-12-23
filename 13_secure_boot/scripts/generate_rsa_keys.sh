#!/bin/bash
# Generate an RSA key pair: the private key signs, the public one verifies.
#
#   generate_rsa_keys.sh <dir>/<name>.key    also writes <name>.pub and <name>.crt
set -euo pipefail

KEY="$1"
BASE="${KEY%.key}"

mkdir -p "$(dirname "$KEY")"
umask 077
openssl genrsa -out "$KEY" 2048 2>/dev/null
openssl rsa -in "$KEY" -pubout -out "$BASE.pub" 2>/dev/null
# mkimage reads the public key from a certificate.
openssl req -batch -new -x509 -key "$KEY" -subj "/CN=$(basename "$BASE")" -out "$BASE.crt"
echo "Private key: $KEY"
echo "Public key:  $BASE.pub"
