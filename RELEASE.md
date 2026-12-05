# Release and signing

This page records how to publish a verifiable release. It does not create a tag,
signature, or GitHub release by itself.

## Audited revisions

| Revision | Role |
| --- | --- |
| `305b6312e790654f14f302fa4fd5146ad76ab002` | Evidence capture and first independent assessment |
| `835c6cf58b722526c01dd5d6965a318007f3b703` | Documentation, CI, and tooling hardening; re-assessed |

The evidence in `certificates/` was captured during the `305b631` run. Later
commits do not modify the three evidence directories or their `SHA256SUMS`
manifests. A release should name both the evidence-capture revision and the
published HEAD so readers can separate the two.

## Before tagging

From the repository root:

```bash
git status --short          # must be clean
bash scripts/verify-evidence.sh
bash scripts/check-git-history.sh
python3 scripts/check-yaml.py
python3 scripts/check-markdown-links.py
python3 scripts/check-secrets.py
python3 scripts/check-supply-chain.py
```

Also confirm the GitHub Actions run for the intended commit is green.

## Signed tag

Use a signing key you control, and publish the public key or keyless identity so
readers can verify it:

```bash
git tag -s v1.1.0 -m "OpenShift post-quantum TLS PoC v1.1.0"
git verify-tag v1.1.0
git push origin v1.1.0
```

Keep the tag on the commit that was actually reviewed. Do not move or force-push
a published tag.

## Signed evidence manifests

Checksums prove consistency, not authorship. Sign the manifests after the working
tree is final:

```bash
for dir in \
  certificates/baseline-20261205T104913Z \
  certificates/verified-20261205T123145Z \
  certificates/pqc-verified-20261205T123920Z; do
  cosign sign-blob --yes "$dir/SHA256SUMS" > "$dir/SHA256SUMS.sig"
  cosign verify-blob --signature "$dir/SHA256SUMS.sig" \
    --key cosign.pub "$dir/SHA256SUMS"
done
```

Do not commit a generated signature unless you intend to publish the matching
public key and verification instructions. Attach the signatures to the release
instead if that is your publication model.

## SBOM and provenance

Generate and attest the diagnostic image with `syft` and `cosign` as described in
[SUPPLY-CHAIN.md](SUPPLY-CHAIN.md). Attach the SBOM, signature, attestation, and
the recorded image digest to the release.

## Release notes

State plainly that:

- the TLS transcripts are recorded evidence from the original run, not an
  independent live retest by the release author;
- the public API and ingress use RSA certificates with hybrid ML-KEM key
  exchange, not ML-DSA authentication;
- only the private diagnostic route uses ML-DSA;
- the deployment was not run in FIPS mode and is not a FIPS validation;
- a forced production renewal was not exercised;
- the CI run validates static repository checks, not the live deployment.

## Checklist

- [ ] Working tree clean and CI green on the release commit
- [ ] Evidence checksums and Git history scan pass
- [ ] Signed tag created and verified
- [ ] Evidence manifests signed and verified
- [ ] SBOM/provenance attached where available
- [ ] Release notes name the evidence revision and the published HEAD
- [ ] No private keys, kubeconfigs, tokens, or passphrases are attached
