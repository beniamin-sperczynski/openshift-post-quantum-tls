#!/usr/bin/env bash
# Create a private ML-DSA-65 CA on first use, then issue a new server leaf.
# Override the hostname and validity with environment variables.
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"

host=${PQC_HOST:-pqc-poc.apps.demo.redhat.consulting}
ca_cn=${PQC_CA_CN:-Demo PQC Root CA}
ca_days=${PQC_CA_DAYS:-365}
leaf_days=${PQC_LEAF_DAYS:-90}
private_dir=${PQC_PRIVATE_DIR:-private}

if [[ ! $host =~ ^[A-Za-z0-9.-]+$ ]]; then
  echo "Invalid PQC_HOST: $host" >&2
  exit 1
fi
if [[ $ca_cn == */* ]]; then
  echo 'PQC_CA_CN must not contain a slash.' >&2
  exit 1
fi
if [[ ! $ca_days =~ ^[0-9]+$ ]] || (( ca_days <= 0 )); then
  echo 'PQC_CA_DAYS must be a positive integer.' >&2
  exit 1
fi
if [[ ! $leaf_days =~ ^[0-9]+$ ]] || (( leaf_days <= 0 )); then
  echo 'PQC_LEAF_DAYS must be a positive integer.' >&2
  exit 1
fi

mkdir -p "$private_dir"
cd "$private_dir"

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
  openssl req -new -x509 -key ca.key "${req_key_args[@]}" -out ca.crt -days "$ca_days" \
    -subj "/CN=$ca_cn" \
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
  -subj "/CN=$host"
cat > "$issuance_dir/server.ext" <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:$host
EOF
openssl x509 -req -in "$issuance_dir/server.csr" \
  -CA ca.crt -CAkey ca.key "${req_key_args[@]}" -set_serial "0x$(openssl rand -hex 16)" \
  -out "$issuance_dir/server.crt" -days "$leaf_days" -extfile "$issuance_dir/server.ext"
openssl verify -CAfile ca.crt -purpose sslserver \
  -verify_hostname "$host" "$issuance_dir/server.crt"
printf 'Certificate directory: %s/%s\n' "$PWD" "$issuance_dir"
