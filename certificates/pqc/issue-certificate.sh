#!/usr/bin/env bash
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
mkdir -p private
cd private
openssl list -signature-algorithms | grep -q ML-DSA-65 || {
  echo 'ML-DSA-65 is unavailable: use a compatible OpenSSL 3.5+ build.' >&2
  exit 1
}
genpkey_args=()
req_key_args=()
if [[ -n ${PQC_CA_PASSPHRASE_FILE:-} ]]; then
  genpkey_args=(-pass "file:$PQC_CA_PASSPHRASE_FILE")
  req_key_args=(-passin "file:$PQC_CA_PASSPHRASE_FILE")
fi
if [[ ! -e ca.key && ! -e ca.crt ]]; then
  openssl genpkey -algorithm ML-DSA-65 -aes-256-cbc \
    "${genpkey_args[@]}" -out ca.key
  openssl req -new -x509 -key ca.key "${req_key_args[@]}" -out ca.crt -days 365 \
    -subj '/CN=Demo PQC Root CA' \
    -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign'
elif [[ ! -s ca.key || ! -s ca.crt ]]; then
  echo 'Incomplete CA files; restore the matching CA key and certificate before continuing.' >&2
  exit 1
fi
openssl x509 -in ca.crt -checkend 7776000 -noout || {
  echo 'CA expires within 90 days; plan CA rotation before issuing another leaf.' >&2
  exit 1
}
# Use new names on every run so the currently deployed files are preserved.
issuance_dir=$(mktemp -d issuance.XXXXXXXX)
openssl genpkey -algorithm ML-DSA-65 -out "$issuance_dir/server.key"
openssl req -new -key "$issuance_dir/server.key" -out "$issuance_dir/server.csr" \
  -subj '/CN=pqc-poc.apps.demo.redhat.consulting'
cat > "$issuance_dir/server.ext" <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:pqc-poc.apps.demo.redhat.consulting
EOF
openssl x509 -req -in "$issuance_dir/server.csr" \
  -CA ca.crt -CAkey ca.key "${req_key_args[@]}" -set_serial "0x$(openssl rand -hex 16)" \
  -out "$issuance_dir/server.crt" -days 90 -extfile "$issuance_dir/server.ext"
openssl verify -CAfile ca.crt -purpose sslserver \
  -verify_hostname pqc-poc.apps.demo.redhat.consulting "$issuance_dir/server.crt"
printf 'Certificate directory: %s/%s\n' "$PWD" "$issuance_dir"
