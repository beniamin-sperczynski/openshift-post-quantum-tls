FROM mirror.gcr.io/library/debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && openssl list -signature-algorithms | grep -q ML-DSA-65 \
    && openssl list -tls-groups -tls1_3 | grep -q X25519MLKEM768
USER 1001
EXPOSE 8443
ENTRYPOINT ["openssl", "s_server"]
CMD ["-accept", "8443", "-cert", "/tls/tls.crt", "-key", "/tls/tls.key", "-tls1_3", "-groups", "X25519MLKEM768", "-www"]
