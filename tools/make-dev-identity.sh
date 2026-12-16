#!/bin/sh
# make-dev-identity: makes a signing identity for builds on this Mac, once.
#
#   tools/make-dev-identity.sh
#
# macOS ties the Input Monitoring permission to an app's signature. An ad hoc signature is
# different for every build, so the permission has to be allowed again after each one. Signed
# with the same identity every time, the app keeps it. This makes such an identity: a
# certificate that vouches only for itself, with its key, in your login keychain, named
# "Wingmirror Development". tools/make-app.sh uses it when it is there.
#
# It is for building on your own Mac. It means nothing to any other Mac, so it is no substitute
# for a Developer ID when the app is given to someone else (see tools/make-release.sh).
#
# The first build signed with it asks once whether codesign may use the key: choose Always Allow.
# To take the identity away again, delete "Wingmirror Development" in Keychain Access.

set -eu
NAME="Wingmirror Development"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
  echo "\"$NAME\" is already in your keychain; nothing to do."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -r "$WORK"' EXIT

cat > "$WORK/request.conf" <<CONF
[ req ]
distinguished_name = subject
x509_extensions = for_signing
prompt = no
[ subject ]
CN = $NAME
[ for_signing ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF

# Ten years: it only ever signs builds on this Mac.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/request.conf" -keyout "$WORK/key.pem" -out "$WORK/certificate.pem" 2>/dev/null

# The keychain takes the pair as one file, which has to have a password; it is used here and
# thrown away with the file.
PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$WORK/key.pem" -in "$WORK/certificate.pem" \
  -out "$WORK/identity.p12" -passout "pass:$PASS"

KEYCHAIN="$(security default-keychain -d user | sed 's/^ *"//; s/"$//')"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
  echo "\"$NAME\" is in your keychain."
  echo "Build with tools/make-app.sh as before. The first build asks whether codesign may use the"
  echo "key (choose Always Allow), and Input Monitoring has to be allowed one last time."
else
  echo "The identity was imported but macOS does not list it for signing." >&2
  echo "Open Keychain Access, find \"$NAME\" under My Certificates, and check it has its key." >&2
  exit 1
fi
