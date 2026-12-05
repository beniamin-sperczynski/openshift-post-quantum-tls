# OpenShift post-quantum TLS proof of concept

This repository records a post-quantum TLS deployment on Red Hat OpenShift
4.22.22. The work finished on 5 December 2026. The checks described below passed
when they were captured. They are reported experimental evidence, not an
independent live retest.

The test covers two different post-quantum mechanisms:

- **ML-KEM** protects key exchange. The API, ingress, and test route negotiate
  TLS 1.3 with the hybrid `X25519MLKEM768` group.
- **ML-DSA** protects certificate authentication. A private test route serves an
  ML-DSA-65 certificate and is verified with a compatible OpenSSL client.

The public API and ingress certificates are RSA-2048. They provide public trust
and hybrid ML-KEM key exchange. They do not provide ML-DSA authentication. Only
the private test route uses ML-DSA. This is a proof of concept, not a production
PKI.

## Final result

| Endpoint | Certificate | Key exchange | Authentication | Trust |
| --- | --- | --- | --- | --- |
| `api.demo.redhat.consulting:6443` | Let's Encrypt RSA-2048 | TLS 1.3 `X25519MLKEM768` | RSA-PSS | Public |
| `*.apps.demo.redhat.consulting:443` | Let's Encrypt RSA-2048 wildcard | TLS 1.3 `X25519MLKEM768` | RSA-PSS | Public |
| `pqc-poc.apps.demo.redhat.consulting:443` | Private ML-DSA-65 | TLS 1.3 `X25519MLKEM768` | ML-DSA-65 | Private PoC CA |

cert-manager is configured to renew the API and ingress certificates. A forced
production renewal was not run; see [Renewal](#renewal). The ML-DSA certificate
is issued manually from a private CA.

## Before and after

| Area | Initial state | Final state |
| --- | --- | --- |
| API certificate | Private RSA, issued by `kube-apiserver-lb-signer` | Let's Encrypt RSA-2048, issuer YR2 |
| Ingress certificate | Private RSA wildcard | Let's Encrypt RSA-2048 wildcard, issuer YR1 |
| Public trust | Failed on the test host's trust store | Public chain verifies |
| Key exchange | TLS 1.3 `X25519MLKEM768` | TLS 1.3 `X25519MLKEM768` |
| Post-quantum authentication | None observed | ML-DSA-65 on the private test route |
| cert-manager | Not installed | Operator 1.21.0 tested; manifest follows `stable-v1` |
| Test route | Namespace absent | Deployment and passthrough Route active |

The platform already supported post-quantum key exchange at the start. The work
added public certificate trust and a working ML-DSA authentication path. The
detailed comparison is in [FINAL-SUMMARY.md](FINAL-SUMMARY.md).

## Trust boundaries

The public API and ingress terminate TLS on OpenShift with publicly trusted RSA
certificates. The hybrid group protects key establishment only.

The ML-DSA path is deliberately separate. The application terminates TLS behind
a passthrough Route, so the OpenShift router forwards the handshake without
terminating it. The ML-DSA certificate therefore belongs in the pod, not on the
Route. This is why the public API and ingress can use ordinary Web PKI
certificates while the private route demonstrates ML-DSA authentication.

## What was deployed

- Red Hat cert-manager Operator 1.21.0 was the tested release. `operator.yaml`
  follows the moving `stable-v1` channel, so a future install may resolve to a
  newer release. Review the InstallPlan before approving it.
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
Debian 13 provides ML-DSA and runs on the older CPU baseline. The Debian base
and package versions are pinned; see [SUPPLY-CHAIN.md](SUPPLY-CHAIN.md).

## Repository layout

```text
README.md                       This overview
FINAL-SUMMARY.md                Initial versus final state
EVIDENCE-METHODOLOGY.md         Capture, sanitization, and hash method
SUPPLY-CHAIN.md                 Image pinning, SBOM, provenance, and CI pins
RELEASE.md                      Signed release and evidence-signing checklist
LICENSE                         Apache License 2.0
NOTICE                          Copyright notice
.env.example                    Non-secret script parameters
.gitleaks.toml                  History-scan allowlist for public hashes
.github/workflows/ci.yml        Static CI checks
.github/requirements-ci.txt     Hash-pinned PyYAML for CI
scripts/
  check-git-history.sh          Pinned Gitleaks history scan
  check-markdown-links.py       Relative Markdown link check
  check-secrets.py              Credential-pattern scan
  check-supply-chain.py         Image and package pin check
  check-yaml.py                 YAML parser check
  verify-evidence.sh            SHA256SUMS verification
certificates/
  FINAL-BASELINE.txt            Completed state and evidence hashes
  BASELINE-FINDINGS.txt         State before any change
  DEPLOY.txt                    Deployment procedure
  ROLLOUT-RESULTS.txt           Deployment results and renewal notes
  operator.yaml                 cert-manager Operator subscription
  issuers.yaml                  Let's Encrypt staging and production issuers
  platform-certificates.yaml    API and ingress Certificate resources
  staging-check.yaml            Staging DNS-01 validation Certificate
  cert-manager-dns-merge.sh     Merge-aware DNS resolver patch helper
  activate-platform-certificates.py
                                Inspect, prepare, activate, and roll back
  capture-baseline.sh           Read-only pre-change evidence capture
  capture-rollout.sh            Post-change evidence capture
  verify-platform-tls.sh        API, console, OAuth, and backend TLS checks
  test-renewal.sh               Staging-only cert-manager renewal test
  pqc/
    issue-certificate.sh        Private ML-DSA-65 CA and leaf issuance
    renew-leaf.sh               Reissue, update the Secret, restart the server
    check-expiry.sh             CA and leaf expiry report
    build-and-deploy.sh         Build and deploy by immutable image digest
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

The scripts read these environment variables. Defaults match the recorded
demonstration; replace them for your environment.

| Variable | Default | Purpose |
| --- | --- | --- |
| `API_HOST` | `api.demo.redhat.consulting` | API hostname |
| `APPS_DOMAIN` | `apps.demo.redhat.consulting` | Ingress applications domain |
| `CONSOLE_HOST` | `console-openshift-console.$APPS_DOMAIN` | Console hostname |
| `OAUTH_HOST` | `oauth-openshift.$APPS_DOMAIN` | OAuth hostname |
| `PQC_HOST` | `pqc-poc.$APPS_DOMAIN` | ML-DSA test hostname |
| `KUBECONFIG` | `$HOME/.kube/config` | Cluster credentials |
| `EVIDENCE_ROOT` | script directory | Evidence output root |
| `CAFILE` | `/etc/pki/tls/certs/ca-bundle.crt` | Public trust store |
| `BACKENDS` | discovered with `oc` | Space-separated API backend IPs |

The same parameters, without secrets, are listed in
[.env.example](.env.example).

Follow [certificates/DEPLOY.txt](certificates/DEPLOY.txt) in order. The main
steps are:

1. Check the cluster and DNS.
2. Store the Cloudflare API token as a Kubernetes Secret.
3. Validate DNS-01 with Let's Encrypt staging.
4. Issue the production API and ingress certificates.
5. Activate the certificates and watch the rollout. The activation helper runs
   `inspect`, `prepare`, and `activate` (add `--dry-run` to preview the patches),
   and `rollback --backup <dir>` restores only the changed fields.
6. Issue the private ML-DSA certificate.
7. Build and deploy the diagnostic TLS server by image digest.
8. Verify both post-quantum operations.
9. Exercise renewal in staging or another nonproduction environment.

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

`-sigalgs mldsa65` is required for the client used in the recorded capture. The
capture client was OpenSSL 3.5.5. Its `openssl list -signature-algorithms`
output included ML-DSA-65, but its default TLS signature-algorithm offer did not
complete the ML-DSA handshake. Explicitly selecting `mldsa65` succeeded.

Current RHEL 10.1+ documentation enables ML-DSA in the standard crypto policies,
so this is a client-environment observation, not a general RHEL limitation. If
your client still fails, record the environment before attributing the failure
to policy:

```bash
openssl version -a
update-crypto-policies --show
openssl list -providers
openssl list -signature-algorithms
```

Browsers do not yet support ML-DSA certificates, so this endpoint is for
diagnostic TLS clients.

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
- [Evidence methodology](EVIDENCE-METHODOLOGY.md)
- [Release and signing checklist](RELEASE.md)

Each evidence directory includes a `SHA256SUMS` manifest. The methodology page
explains what was captured, how backend addresses were sanitized, and what the
hashes do and do not prove. The evidence directories are not modified by the
documentation, CI, or tooling changes in later commits.

## Renewal

cert-manager is configured to renew the Let's Encrypt Certificates and rewrite
the same Secrets. OpenShift supports hot reload of API named certificates and
ingress default certificates, but a forced production renewal was not run in
this project.

- `certificates/test-renewal.sh` exercises renewal for the disposable staging
  Certificate only. It does not test API or ingress hot reload. A nonproduction
  hot-reload procedure is documented in
  [certificates/DEPLOY.txt](certificates/DEPLOY.txt); it was not executed in the
  recorded run.
- `certificates/pqc/renew-leaf.sh` issues a new ML-DSA leaf, updates
  `pqc-poc-tls`, and restarts the diagnostic Deployment.
- `certificates/pqc/check-expiry.sh` reports the remaining CA and leaf validity.
- Before CA expiry, follow the rollover steps in
  [certificates/DEPLOY.txt](certificates/DEPLOY.txt) and distribute the new
  trust anchor before removing the old one.

## FIPS mode

This was not a FIPS-mode deployment. OpenShift documents `X25519MLKEM768` as a
post-quantum hybrid group that is not FIPS-approved and should be ignored by
components operating in FIPS mode. RHEL 10.1+ enables post-quantum algorithms in
its predefined crypto policies, including the FIPS policy, but that is a
policy-layer capability. It does not make this topology FIPS-validated.

Do not infer FIPS validation from this PoC. A FIPS deployment needs a separate
design, validation, and evidence set, including the ML-KEM groups that the
platform documents for FIPS mode.

## Supply chain

- The diagnostic image base is pinned by digest in the Dockerfile.
- The Debian package versions used by the build are pinned.
- `pqc/workload.yaml` references the recorded image by digest, not `:latest`.
- `pqc/build-and-deploy.sh` builds, resolves the new image digest, and applies
  the manifest with that digest.
- The image writes a package inventory to
  `/usr/local/share/package-inventory.txt`.
- CI actions are pinned by commit SHA, the runner is fixed at `ubuntu-24.04`,
  PyYAML is version- and hash-pinned, and Gitleaks is downloaded at a pinned
  version and verified by SHA-256.
- Full SBOM and provenance commands, the recorded image digest, Debian snapshot
  guidance, and CI supply-chain details are in
  [SUPPLY-CHAIN.md](SUPPLY-CHAIN.md).

## Limits

This test does not show that the whole platform is post-quantum secure. The
public certificates are RSA. The ML-DSA path uses a private CA, manual renewal,
and diagnostic clients. The server is `openssl s_server`, not a production
application. Browsers do not yet support ML-DSA certificates, and the private
CA is not in public trust stores.

The ML-DSA path is lab-only. It has no automated trust-anchor distribution, CA
rollover, revocation service, incident-response process, or HSM/KMS-backed key
protection. Do not use it as a production issuance service.

The deployment was not run in FIPS mode. etcd encryption and internal service
traffic were not re-architected. The endpoint checks describe the TLS
terminators reached from the test host, not every internal connection or an
unseen load balancer backend.

No signed SBOM, image signature, or provenance attestation is published for the
recorded diagnostic image. [RELEASE.md](RELEASE.md) and
[SUPPLY-CHAIN.md](SUPPLY-CHAIN.md) describe how to add them.

This repository is a crypto-agility experiment, not a production PKI
architecture. It does not show that every OpenShift communication path is
quantum-resistant.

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

CI scans the checkout for credential patterns, runs a pinned Gitleaks scan over
all reachable Git history, and verifies the evidence checksums. See
[.github/workflows/ci.yml](.github/workflows/ci.yml) and
[RELEASE.md](RELEASE.md) for the signing checklist. The CI checks are static and
do not contact the cluster or reproduce the deployment.

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) and
[NOTICE](NOTICE).

Copyright 2026 The OpenShift Post-Quantum TLS Project Authors.

Red Hat, OpenShift, and Let's Encrypt are trademarks of their respective
owners. This repository is not an official Red Hat publication.
