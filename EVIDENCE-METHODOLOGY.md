# Evidence methodology

This page describes how the evidence in `certificates/` was captured, what was
sanitized before publication, and what the checksums prove. It is intended to
let a reader audit the claims in `README.md` and `FINAL-SUMMARY.md` without
mistaking reported evidence for an independent live retest.

## Assessed revisions

| Revision | Role |
| --- | --- |
| `305b6312e790654f14f302fa4fd5146ad76ab002` | Evidence capture and first independent assessment |
| `835c6cf58b722526c01dd5d6965a318007f3b703` | Documentation, CI, and tooling hardening; re-assessed |

The evidence directories were captured during the `305b631` run. The later
commit adds documentation, CI, parameterized tooling, and renewal helpers; it
does not modify the three evidence directories or their `SHA256SUMS` manifests.
Branch links are mutable, so the commit SHAs are the stable references.

## Capture timeline

| Capture | UTC | Contents |
| --- | --- | --- |
| Initial baseline | 2026-12-05T10:49:13Z to 10:49:16Z | Cluster state and TLS probes before any change |
| Platform verification | 2026-12-05T12:31:46Z | API, ingress, console, OAuth, and API backend probes after activation |
| ML-DSA verification | 2026-12-05T12:39:21Z | Private CA and leaf, workload state, positive handshake, negative control |

The initial capture ran on a bastion at `203.0.113.10` with OpenSSL 3.5.5 and
`oc` 4.22.3. It used the existing `/home/admin/.kube/config`; the kubeconfig
contents were not copied into the evidence.

## Evidence directories

| Directory | Purpose |
| --- | --- |
| `baseline-20261205T104913Z` | Read-only cluster and endpoint baseline |
| `verified-20261205T123145Z` | Post-rollout platform and public endpoint verification |
| `pqc-verified-20261205T123920Z` | ML-DSA CA, leaf, workload, positive test, and negative control |

Each directory contains commands, transcripts, object descriptions, public
certificates, and a `SHA256SUMS` manifest. The final baseline records the
SHA-256 of each manifest.

## How the checksums are built

For each capture:

1. Commands and transcripts are written into a new directory.
2. Public certificate material is extracted from the captured output or read
   from the cert-manager Secret.
3. Backend IP addresses are replaced with documentation addresses.
4. A `SHA256SUMS` manifest is generated over the sanitized files:

   ```bash
   find . -type f ! -name SHA256SUMS -print0 |
     sort -z | xargs -0 sha256sum > SHA256SUMS
   ```

5. The manifest's own SHA-256 is recorded in
   `certificates/FINAL-BASELINE.txt`.

The original, unsanitized captures remain on the administration host. They are
not published.

## Sanitization

- The three API backend addresses in the published transcripts are
  documentation addresses (`203.0.113.11`, `203.0.113.12`, `203.0.113.13`).
  The real addresses are not in the repository.
- Service hostnames under `demo.redhat.consulting` are retained because they
  appear in the public certificates and are needed to check the evidence.
- Public certificate chains, public CA certificates, fingerprints, serial
  numbers, and expiry dates are retained.
- Private keys, kubeconfigs, API tokens, and passphrases are excluded by
  `.gitignore` and were not published.

## Known gaps

The recorded run did not capture everything a production assessment would
require:

- `update-crypto-policies --show` was not recorded for the client used in the
  ML-DSA negative control. The capture does include the OpenSSL version and the
  client's advertised signature algorithms. Current `capture-pqc-evidence.sh`
  records the OS release, OpenSSL build, crypto policy, providers, signature
  algorithms, TLS groups, and command exit codes for future runs.
- A forced production certificate renewal was not run. Renewal scheduling was
  checked, and `certificates/test-renewal.sh` is provided for a staging-only
  exercise.
- The deployment was not run in FIPS mode, and the evidence does not establish
  a FIPS boundary.
- The checksums prove the checked-in sanitized files, not that the original
  bastion output was never altered before sanitization.
- The endpoint probes describe the TLS terminators reached from the bastion.
  They do not describe every internal cluster connection or an unseen load
  balancer backend.

## Verifying the evidence

From the repository root on a host with `sha256sum`:

```bash
bash scripts/verify-evidence.sh
```

Or verify one directory directly:

```bash
cd certificates/verified-20261205T123145Z
sha256sum -c SHA256SUMS
```

CI runs the same check on every push and pull request. It also runs a pinned
Gitleaks scan over all reachable Git history. The expected manifest hashes are
listed in `certificates/FINAL-BASELINE.txt`.

## Optional signing

Checksums detect accidental changes, but anyone who can rewrite a manifest can
recompute them. To strengthen the record, sign each manifest with a key you
control and publish the signature and public key alongside the release:

```bash
cosign sign-blob --yes certificates/verified-20261205T123145Z/SHA256SUMS \
  > verified-20261205T123145Z.sig
cosign verify-blob --signature verified-20261205T123145Z.sig \
  --key cosign.pub certificates/verified-20261205T123145Z/SHA256SUMS
```

The recorded run did not publish signatures. A tag or release gives readers a
stable reference; tag the published hardening commit, not only the
evidence-capture commit, and name both in the release notes. See
[RELEASE.md](RELEASE.md) for the checklist and signing commands.
