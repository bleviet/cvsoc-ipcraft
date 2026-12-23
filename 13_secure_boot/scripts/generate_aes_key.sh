#!/bin/bash
# Generate a random AES-256 key in the format of quartus_cpf.
#
#   generate_aes_key.sh <file.key> <key id>
set -euo pipefail

FILE="$1"
KEY_ID="$2"

mkdir -p "$(dirname "$FILE")"
umask 077
echo "KEY $KEY_ID = $(openssl rand -hex 32 | tr '[:lower:]' '[:upper:]');" > "$FILE"
echo "AES-256 key $KEY_ID: $FILE. Whoever has this file can decrypt the design."
