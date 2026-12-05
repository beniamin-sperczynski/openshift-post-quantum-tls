# syntax=docker/dockerfile:1
# Debian 13 slim is used because the cluster nodes expose x86-64-v2 without AVX2
# and UBI10 requires x86-64-v3. The base index and the packages are pinned so a
# rebuild cannot silently change the TLS implementation.
FROM mirror.gcr.io/library/debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

ARG OPENSSL_VERSION=3.5.10-1~deb13u1
ARG LIBSSL_VERSION=3.5.10-1~deb13u1
ARG CA_CERTIFICATES_VERSION=20250419+deb13u1

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        "openssl=${OPENSSL_VERSION}" \
        "libssl3t64=${LIBSSL_VERSION}" \
        "ca-certificates=${CA_CERTIFICATES_VERSION}" \
    && rm -rf /var/lib/apt/lists/* \
    && openssl list -signature-algorithms | grep -q ML-DSA-65 \
    && openssl list -tls-groups -tls1_3 | grep -q X25519MLKEM768 \
    && { printf 'debian='; cat /etc/debian_version; \
         dpkg-query -W -f='${Package} ${Version}\n' \
           openssl libssl3t64 ca-certificates; } \
       > /usr/local/share/package-inventory.txt

USER 1001
EXPOSE 8443
ENTRYPOINT ["openssl", "s_server"]
CMD ["-accept", "8443", "-cert", "/tls/tls.crt", "-key", "/tls/tls.key", "-tls1_3", "-groups", "X25519MLKEM768", "-www"]
