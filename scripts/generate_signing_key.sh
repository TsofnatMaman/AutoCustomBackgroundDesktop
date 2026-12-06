#!/usr/bin/env bash
# Generates the release signing key pair.
#   private key -> the file named by $1 (default release-signing-key.pem); store it
#                  ONLY as the GitHub secret RELEASE_SIGNING_KEY, then delete the file.
#   public key  -> printed as XML; paste it into $releasePublicKeyXml in Src/install.ps1.
set -euo pipefail
out="${1:-release-signing-key.pem}"
[ -e "$out" ] && { echo "Refusing to overwrite $out" >&2; exit 1; }
umask 077
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$out"
modulus_hex="$(openssl rsa -in "$out" -noout -modulus | sed 's/^Modulus=//')"
python3 - "$modulus_hex" <<'PY'
import base64, sys
modulus = base64.b64encode(bytes.fromhex(sys.argv[1])).decode()
print(f"<RSAKeyValue><Modulus>{modulus}</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>")
PY
echo "Private key written to $out - add it as the RELEASE_SIGNING_KEY secret, then delete the file." >&2
