#!/usr/bin/env bash
# Creates the stable self-signed code-signing identity myBar is signed with.
#
# Why this exists: signing with `codesign -s -` (ad-hoc) makes the app's designated
# requirement a hash of the binary, so macOS pins the Accessibility grant to that exact
# build and every rebuild silently invalidates it. A certificate-based requirement
# (identifier + certificate) survives rebuilds, so the grant is asked for once.
#
# Run once. The keypair lives outside the repo, in ~/.mybar-signing.
set -euo pipefail

NAME="myBar Self-Signed"
DIR="$HOME/.mybar-signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
P12_PASS="$(openssl rand -hex 16)"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
    echo "identity '$NAME' already exists"
    exit 0
fi

umask 077
mkdir -p "$DIR"
cd "$DIR"

cat > ext.cnf <<'EOF'
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = myBar Self-Signed
[v3]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout key.pem -out cert.pem -config ext.cnf 2>/dev/null

openssl pkcs12 -export -inkey key.pem -in cert.pem -out identity.p12 \
    -name "$NAME" -passout "pass:$P12_PASS" 2>/dev/null

# -A lets codesign use the key without a per-build keychain prompt.
security import identity.p12 -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign -A >/dev/null

# Trust it for code signing only, in the user trust domain.
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" cert.pem

rm -f identity.p12
echo "created identity '$NAME' ($DIR/cert.pem)"
