# Final summary

The work finished on 5 December 2026 on OpenShift 4.22.22. This page compares
the state before the work with the state after it.

## Initial state

The API and ingress endpoints already negotiated TLS 1.3 with the hybrid
`X25519MLKEM768` key-exchange group. Their certificates were RSA and were signed
by private OpenShift certificate authorities. The test host's trust store
rejected those chains. cert-manager was not installed, the `pqc-poc` namespace
did not exist, and no ML-DSA authentication was present.

Post-quantum key exchange was already working. Public trust and post-quantum
authentication were not.

## Final state

The API and ingress now serve public Let's Encrypt RSA certificates managed by
cert-manager. A separate private route serves an ML-DSA-65 certificate and is
verified end to end.

| Area | Initial state | Final state |
| --- | --- | --- |
| Cluster | OpenShift 4.22.22, 9 nodes Ready, 34 operators healthy | Same cluster, no platform-wide TLS redesign |
| API certificate | Private RSA, issued by `kube-apiserver-lb-signer` | Let's Encrypt RSA-2048, issuer YR2 |
| API trust | Failed on the test host's trust store | Public chain verifies |
| Ingress certificate | Private RSA wildcard | Let's Encrypt RSA-2048 wildcard, issuer YR1 |
| Ingress trust | Failed on the test host's trust store | Public chain verifies |
| Key exchange | TLS 1.3 `X25519MLKEM768` | TLS 1.3 `X25519MLKEM768` |
| Public authentication | RSA-PSS | RSA-PSS |
| Post-quantum authentication | None observed | ML-DSA-65 on the private test route |
| cert-manager | Not installed | Operator 1.21.0 tested; subscription follows `stable-v1` |
| Test route | Namespace absent | Deployment, Service, and passthrough Route active |
| Renewal | Cluster-managed certificates | cert-manager scheduled; forced production renewal not exercised |
| FIPS mode | Not in scope | Still out of scope; hybrid ML-KEM is not FIPS-approved |

## What changed

- Installed the Red Hat cert-manager Operator 1.21.0 on `stable-v1`. That channel
  moves; a later install can resolve to a newer operator, so review the InstallPlan.
- Added Cloudflare DNS-01 ClusterIssuers and validated them with Let's Encrypt
  staging.
- Issued and activated a Let's Encrypt certificate for
  `api.demo.redhat.consulting` in `openshift-config`.
- Issued and activated a Let's Encrypt wildcard certificate for
  `*.apps.demo.redhat.consulting` in `openshift-ingress`.
- Updated the API named certificate and the ingress default certificate. The
  kube-apiserver rollout completed at revision 19 on all three control-plane
  nodes.
- Created a private ML-DSA-65 CA and a 90-day server certificate for
  `pqc-poc.apps.demo.redhat.consulting`.
- Deployed the certificate in a diagnostic `openssl s_server` pod and exposed it
  through a TLS passthrough Route.
- Verified the public endpoints with the system trust store and verified the
  ML-DSA route with an OpenSSL client that offers `mldsa65`.

## What did not change

- The cluster already supported hybrid ML-KEM key exchange before the work.
- The public certificates are still RSA. They do not provide ML-DSA
  authentication.
- The ML-DSA route uses a private CA, manual renewal, and diagnostic clients.
  Browsers do not yet support ML-DSA certificates.
- etcd encryption and internal service traffic were not re-architected. This is
  not a claim that the whole platform is post-quantum secure.
- The deployment was not run in FIPS mode. `X25519MLKEM768` is not FIPS-approved
  and is ignored by components in FIPS mode; this is not a FIPS validation.
  RHEL 10.1+ enables PQC in predefined policies, including the FIPS policy, but
  that policy-layer capability does not validate this topology.
- A forced production certificate renewal was not run. Renewal scheduling was
  checked, and a staging-only test script is provided.

## Verification

| Check | Result |
| --- | --- |
| API `api.demo.redhat.consulting:6443` | TLS 1.3, `X25519MLKEM768`, RSA-PSS, `Verify return code: 0` |
| Console and OAuth | TLS 1.3, `X25519MLKEM768`, RSA-PSS, `Verify return code: 0` |
| Three API backends | TLS 1.3, `X25519MLKEM768`, RSA-PSS, `Verify return code: 0` |
| ML-DSA route | `Peer signature type: mldsa65`, `X25519MLKEM768`, `Verify return code: 0` |
| Default client on ML-DSA route | Handshake failure, as expected without ML-DSA support |

The negative control shows that the capture client's default TLS
signature-algorithm offer did not complete the ML-DSA handshake. It is not a
server failure, and it is not evidence that RHEL's DEFAULT crypto policy lacks
ML-DSA. The client was OpenSSL 3.5.5; naming `mldsa65` explicitly succeeded. See
[EVIDENCE-METHODOLOGY.md](EVIDENCE-METHODOLOGY.md) for the client environment and
known gaps.

## Evidence

- [Final baseline](certificates/FINAL-BASELINE.txt): completed state and values.
- [Initial baseline](certificates/BASELINE-FINDINGS.txt): state before any change.
- [Platform verification](certificates/verified-20261205T123145Z/live-tls.txt):
  public endpoints and API backends.
- [ML-DSA verification](certificates/pqc-verified-20261205T123920Z/live-tls-mldsa.txt):
  positive test.
- [Negative control](certificates/pqc-verified-20261205T123920Z/live-tls-default-client.txt):
  default client without an ML-DSA offer.
- [Evidence methodology](EVIDENCE-METHODOLOGY.md): capture, sanitization, and
  checksum method, plus known gaps.

Each evidence directory includes a `SHA256SUMS` manifest. The final baseline
lists the manifest hashes. CI verifies both the manifest contents and the
recorded manifest hashes.
