#!/bin/bash
# Encrypt an FPGA design with AES-256.
#
#   encrypt_bitstream.sh <file.key> <key id> <input.sof> <output.rbf>
#
# Writes the encrypted .rbf and an .ekp, with which quartus_pgm programs the key
# into the FPGA. Runs where quartus_cpf is available (QTOOL in the Makefile).
set -euo pipefail

KEY_FILE="$1"
KEY_ID="$2"
SOF_FILE="$3"
RBF_FILE="$4"

CPF_LOG=$(mktemp)
trap 'rm -f "$CPF_LOG"' EXIT
set +e
quartus_cpf -c \
    --key "${KEY_FILE}:${KEY_ID}" \
    --option=bitstream_compression=on \
    --option=create_ekp_file=on \
    "$SOF_FILE" "$RBF_FILE" 2>&1 | tee "$CPF_LOG"
CPF_EXIT_CODE=${PIPESTATUS[0]}
set -e

# Only the missing licence of the Lite edition is expected. Anything else, such
# as a damaged key file, is a real error.
if [ $CPF_EXIT_CODE -ne 0 ] && ! grep -q 213052 "$CPF_LOG"; then
    echo "Error: quartus_cpf failed (exit code $CPF_EXIT_CODE)." >&2
    exit $CPF_EXIT_CODE
fi

if [ $CPF_EXIT_CODE -ne 0 ]; then
    cat <<'NOTE'

Error 213052 is expected: the free Lite edition of Quartus does not encrypt.
With the Standard edition the same command writes the encrypted .rbf and .ekp.
NOTE
    exit 0
fi

# quartus_cpf names the .ekp after the input.
EKP_FILE="${RBF_FILE%.rbf}.ekp"
mv "${SOF_FILE%.sof}.ekp" "$EKP_FILE"
echo "Encrypted design: $RBF_FILE"
echo "Key programming file: $EKP_FILE"
