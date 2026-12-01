#!/bin/bash
set -euo pipefail
name="MouseLock Code Signing"
mode=install
force=false
while (($#)); do
  case "$1" in
    --name) [[ $# -ge 2 ]] || { echo "--name requires a value" >&2; exit 2; }; name="$2"; shift 2 ;;
    --force) force=true; shift ;;
    --dry-run|--check) mode=check; shift ;;
    -h|--help) echo "Usage: $0 [--name <Cert Name>] [--force] [--dry-run|--check]"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done
if [[ "$mode" == check ]]; then
  security find-identity -p codesigning
  exit 0
fi
command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }
command -v security >/dev/null || { echo "security is required (macOS)" >&2; exit 1; }
if [[ "$force" != true ]] && security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$name\""; then
  printf 'Code signing identity "%s" already exists in keychain. Pass --force to generate a new one.\n' "$name"
  security find-identity -p codesigning | grep -F "\"$name\"" || true
  exit 0
fi
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT INT TERM
cat > "$tmpdir/extensions.cnf" <<'CONF'
[req]
distinguished_name = dn
prompt = no

[dn]
CN = MouseLock Code Signing

[cert]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
subjectKeyIdentifier=hash
CONF
openssl genrsa -out "$tmpdir/private.key" 4096 >/dev/null 2>&1
openssl req -new -x509 -key "$tmpdir/private.key" -out "$tmpdir/certificate.pem" \
  -days 3650 -sha256 -subj "/CN=$name" -config "$tmpdir/extensions.cnf" -extensions cert
pkcs12_args=(-export -inkey "$tmpdir/private.key" -in "$tmpdir/certificate.pem" \
  -out "$tmpdir/signing-identity.p12" -name "$name" -passout pass:mouselock-import)
if openssl pkcs12 -help 2>&1 | grep -q -- '-legacy'; then
  pkcs12_args+=(-legacy)
fi
openssl pkcs12 "${pkcs12_args[@]}"
keychain="$HOME/Library/Keychains/login.keychain-db"
[[ -f "$keychain" ]] || keychain="$HOME/Library/Keychains/login.keychain"
security import "$tmpdir/signing-identity.p12" -k "$keychain" -P 'mouselock-import' -T /usr/bin/codesign -T /usr/bin/security
printf '\nImported "%s" into %s.\n' "$name" "$keychain"
cat <<NEXT
Next steps:
• In Keychain Access, find the certificate, open Trust, and set “Code Signing” to “Always Trust” if local signing requires it.
• To persist local Code Signing trust, export its public certificate and add it as a trust root:
  security find-certificate -c "$name" -p "$keychain" > /tmp/MouseLock-Code-Signing.pem
  security add-trusted-cert -d -r trustRoot -p codeSign -k "$keychain" /tmp/MouseLock-Code-Signing.pem
• Public distribution without Gatekeeper warnings requires an Apple Developer ID Application certificate and xcrun notarytool notarization.
NEXT
