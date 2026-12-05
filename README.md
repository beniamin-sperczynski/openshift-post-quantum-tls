# OpenShift post-quantum TLS proof of concept

This repository records a completed post-quantum TLS deployment on Red Hat
OpenShift 4.22.22. The work finished on 5 December 2026. All checks described
below passed.

The test covers two different post-quantum mechanisms:

- **ML-KEM** protects key exchange. The API, ingress, and test route negotiate
  TLS 1.3 with the hybrid `X25519MLKEM768` group.
- **ML-DSA** protects certificate authentication. A private test route serves an
  ML-DSA-65 certificate and is verified with a compatible OpenSSL client.

The public API and ingress certificates are RSA-2048. They provide public trust
and hybrid ML-KEM key exchange. They do not provide ML-DSA authentication. Only
the private test route uses ML-DSA.

## Final result

| Endpoint | Certificate | Key exchange | Authentication | Trust |
| --- | --- | --- | --- | --- |
| `api.demo.redhat.consulting:6443` | Let's Encrypt RSA-2048 | TLS 1.3 `X25519MLKEM768` | RSA-PSS | Public |
| `*.apps.demo.redhat.consulting:443` | Let's Encrypt RSA-2048 wildcard | TLS 1.3 `X25519MLKEM768` | RSA-PSS | Public |
| `pqc-poc.apps.demo.redhat.consulting:443` | Private ML-DSA-65 | TLS 1.3 `X25519MLKEM768` | ML-DSA-65 | Private PoC CA |

cert-manager renews the API and ingress certificates. The ML-DSA certificate is
issued manually from a private CA.

## Before and after

| Area | Initial state | Final state |
| --- | --- | --- |
| API certificate | Private RSA, issued by `kube-apiserver-lb-signer` | Let's Encrypt RSA-2048, issuer YR2 |
| Ingress certificate | Private RSA wildcard | Let's Encrypt RSA-2048 wildcard, issuer YR1 |
| Public trust | Failed on the test host's trust store | Public chain verifies |
| Key exchange | TLS 1.3 `X25519MLKEM768` | TLS 1.3 `X25519MLKEM768` |
| Post-quantum authentication | None observed | ML-DSA-65 on the private test route |
| cert-manager | Not installed | Operator 1.21.0, automatic renewal |
| Test route | Namespace absent | Deployment and passthrough Route active |

The platform already supported post-quantum key exchange at the start. The work
added public certificate trust and a working ML-DSA authentication path. The
detailed comparison is in [FINAL-SUMMARY.md](FINAL-SUMMARY.md).

## What was deployed

- Red Hat cert-manager Operator 1.21.0 on the `stable-v1` channel.
- Cloudflare DNS-01 ClusterIssuers, tested first with Let's Encrypt staging.
- Let's Encrypt RSA certificates for `api.demo.redhat.consulting` and
  `*.apps.demo.redhat.consulting`, stored in `openshift-config` and
  `openshift-ingress`.
- An API named certificate and an ingress default certificate that use those
  Secrets. The kube-apiserver rollout reached revision 19 on all three
  control-plane nodes.
- A private ML-DSA-65 CA and a 90-day server certificate for the test hostname.
  The certificate is mounted in an `openssl s_server` Deployment and exposed
  through a passthrough Route.
- External checks: hostname, chain, `mldsa65` peer signature, and
  `X25519MLKEM768` key exchange.

The test image uses Debian 13 slim with OpenSSL 3.5.10 instead of UBI10. The
cluster nodes expose x86-64-v2 without AVX2, and UBI10 requires x86-64-v3.
Debian 13 provides ML-DSA and runs on the older CPU baseline.

## Repository layout

```text
README.md                       This overview
FINAL-SUMMARY.md                Initial versus final state
LICENSE                         Apache License 2.0
NOTICE                          Copyright notice
certificates/
  FINAL-BASELINE.txt            Completed state and evidence hashes
  BASELINE-FINDINGS.txt         State before any change
  DEPLOY.txt                    Deployment procedure
  ROLLOUT-RESULTS.txt           Deployment results and renewal notes
  operator.yaml                 cert-manager Operator subscription
  issuers.yaml                  Let's Encrypt staging and production issuers
  platform-certificates.yaml    API and ingress Certificate resources
  staging-check.yaml            Staging DNS-01 validation Certificate
  cert-manager-dns-patch.json   Public resolvers for DNS-01 self-checks
  activate-platform-certificates.py
                                Backup and platform patch helper
  capture-baseline.sh           Read-only pre-change evidence capture
  capture-rollout.sh            Post-change evidence capture
  verify-platform-tls.sh        API, console, OAuth, and backend TLS checks
  pqc/
    issue-certificate.sh        Private ML-DSA-65 CA and leaf issuance
    workload.yaml               Namespace, Deployment, Service, Route
    container/Dockerfile        OpenSSL 3.5 diagnostic TLS server
    capture-pqc-evidence.sh     PoC evidence capture
  baseline-20261205T104913Z/    Initial cluster and endpoint evidence
  verified-20261205T123145Z/    Post-rollout platform evidence
  pqc-verified-20261205T123920Z/
                                ML-DSA PoC evidence
```

Each evidence directory has a `SHA256SUMS` manifest. The final baseline lists
the manifest hashes.

## Reproducing the deployment

Prerequisites:

- OpenShift 4.22 cluster with cluster-admin access and an internal image
  registry, or another registry for the test image.
- A domain whose authoritative DNS is managed in Cloudflare.
- The supported cert-manager Operator installed from the OpenShift catalog.
- An OpenSSL 3.5+ client for ML-DSA issuance and verification.
- A trusted Linux administration host. The procedure uses a bastion, but any
  equivalent host works.

Follow [certificates/DEPLOY.txt](certificates/DEPLOY.txt) in order. The main
steps are:

1. Check the cluster and DNS.
2. Store the Cloudflare API token as a Kubernetes Secret.
3. Validate DNS-01 with Let's Encrypt staging.
4. Issue the production API and ingress certificates.
5. Activate the certificates and watch the rollout.
6. Issue the private ML-DSA certificate.
7. Build and deploy the diagnostic TLS server.
8. Verify both post-quantum operations.
9. Set up renewal and monitoring.

The completed deployment and evidence paths are in
[certificates/ROLLOUT-RESULTS.txt](certificates/ROLLOUT-RESULTS.txt).

## Verification commands

Public endpoints, using the system trust store:

```bash
openssl s_client -connect api.demo.redhat.consulting:6443 \
  -servername api.demo.redhat.consulting \
  -verify_hostname api.demo.redhat.consulting \
  -CAfile /etc/pki/tls/certs/ca-bundle.crt \
  -verify_return_error -tls1_3 -groups X25519MLKEM768 -brief

openssl s_client -connect console-openshift-console.apps.demo.redhat.consulting:443 \
  -servername console-openshift-console.apps.demo.redhat.consulting \
  -verify_hostname console-openshift-console.apps.demo.redhat.consulting \
  -CAfile /etc/pki/tls/certs/ca-bundle.crt \
  -verify_return_error -tls1_3 -groups X25519MLKEM768 -brief
```

Private ML-DSA endpoint:

```bash
openssl s_client -connect pqc-poc.apps.demo.redhat.consulting:443 \
  -servername pqc-poc.apps.demo.redhat.consulting \
  -verify_hostname pqc-poc.apps.demo.redhat.consulting \
  -CAfile certificates/pqc/private/ca.crt \
  -verify_return_error -tls1_3 \
  -groups X25519MLKEM768 -sigalgs mldsa65
```

`-sigalgs mldsa65` is required on RHEL. The default crypto policy does not offer
ML-DSA. Without it, the test server rejects the handshake with "no suitable
signature algorithm". Browsers do not yet support ML-DSA certificates, so this
endpoint is for diagnostic TLS clients.

The private PoC CA key is not in this repository. If you deploy the PoC
yourself, point `-CAfile` at the `ca.crt` created on your administration host.
The public CA certificate from this run is in
`certificates/pqc-verified-20261205T123920Z/ca.crt`. Its private key is not
available.

## Evidence

- [Final baseline](certificates/FINAL-BASELINE.txt)
- [Initial baseline](certificates/BASELINE-FINDINGS.txt)
- [Post-rollout platform verification](certificates/verified-20261205T123145Z/live-tls.txt)
- [ML-DSA PoC verification](certificates/pqc-verified-20261205T123920Z/live-tls-mldsa.txt)
- [Default-client negative control](certificates/pqc-verified-20261205T123920Z/live-tls-default-client.txt)

Each evidence directory includes a `SHA256SUMS` manifest.

## Limits

This test does not show that the whole platform is post-quantum secure. The
public certificates are RSA. The ML-DSA path uses a private CA, manual renewal,
and diagnostic clients. etcd encryption and internal service traffic were not
re-architected. The endpoint checks describe the TLS terminators reached from
the test host, not every internal connection or an unseen load balancer backend.

## Repository contents and secrets

This repository contains no private keys, kubeconfigs, API tokens, or
passwords. The ML-DSA CA private key and passphrase stay on the administration
host under `certificates/pqc/private/`, which Git ignores. The Cloudflare API
token is stored only in the `cert-manager/cloudflare-api-token` Secret. The
public CA certificate from this run is in the ML-DSA evidence folder; the
private key is not.

The service hostnames under `demo.redhat.consulting` are the names used in the
certificates and transcripts. They are kept so the evidence can be checked
against the live names.

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) and
[NOTICE](NOTICE).

Copyright 2026 The OpenShift Post-Quantum TLS Project Authors.

Red Hat, OpenShift, and Let's Encrypt are trademarks of their respective
owners. This repository is not an official Red Hat publication.
