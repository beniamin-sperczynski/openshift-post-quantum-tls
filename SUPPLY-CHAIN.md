# Supply chain and image provenance

The diagnostic TLS server is a small Debian image. The repository pins the base
image and the Debian packages used by the recorded build so a rebuild does not
silently change the cryptographic implementation.

## Pinned inputs

| Item | Value |
| --- | --- |
| Base image | `mirror.gcr.io/library/debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0` |
| Base image, amd64 manifest | `sha256:ab3b3c8c5159eebfca4376430132d53c4d425f869c765ecbe47177a030da575d` |
| `openssl` | `3.5.10-1~deb13u1` |
| `libssl3t64` | `3.5.10-1~deb13u1` |
| `ca-certificates` | `20250419+deb13u1` |
| Recorded application image | `image-registry.openshift-image-registry.svc:5000/pqc-poc/pqc-tls@sha256:af8f0cbf08b71a7723a66559b543967dc167b116788eb04cfc73e1e64ca7ed33` |

The base digest is the multi-architecture index. The package versions are the
defaults in the Dockerfile `ARG` values. Overriding an `ARG` is allowed, but the
resulting image must be recorded with its own digest.

The Dockerfile writes a package inventory into the image at
`/usr/local/share/package-inventory.txt`:

```bash
oc -n pqc-poc exec deployment/pqc-poc -- cat /usr/local/share/package-inventory.txt
```

## Build and deploy

`pqc/build-and-deploy.sh` builds the image, resolves the immutable image
reference, and applies `pqc/workload.yaml` with that digest:

```bash
bash pqc/build-and-deploy.sh
```

The checked-in `pqc/workload.yaml` contains the digest from the recorded run. Do
not deploy the `:latest` tag. To deploy a different build manually:

```bash
image=$(oc -n pqc-poc get imagestreamtag pqc-tls:latest \
  -o jsonpath='{.image.dockerImageReference}')
case "$image" in
  *@sha256:*) ;;
  *) echo 'image is not digest-pinned' >&2; exit 1 ;;
esac
sed "s|^\( *image: \).*|\1${image}|" pqc/workload.yaml | oc apply -f -
```

## SBOM and provenance

The recorded run retained the image digest but did not publish a signed SBOM or
provenance attestation. To produce them from a rebuilt image on a trusted host:

```bash
image=$(oc -n pqc-poc get imagestreamtag pqc-tls:latest \
  -o jsonpath='{.image.dockerImageReference}')

syft "$image" -o spdx-json > sbom.spdx.json
cosign attest --predicate sbom.spdx.json --type spdxjson "$image"
cosign sign "$image"
```

Attach the SBOM, signature, and attestation to the release or evidence record
for that image. The package inventory inside the image is a minimal fallback
when `syft` is unavailable.

## Rebuild reproducibility

The image is immutable by digest and the package versions are pinned, but
`apt-get update` still reads the live Debian mirrors. A Debian point release can
remove an old package version, so a rebuild months later may fail or resolve
differently. For long-term reproducibility, build from a Debian snapshot or
retain the exact `.deb` files with their checksums.

An example snapshot source, to validate before adopting:

```dockerfile
ARG DEBIAN_SNAPSHOT=20261205T000000Z
RUN rm -f /etc/apt/sources.list.d/debian.sources \
    && printf 'deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/%s trixie main\n' \
       "$DEBIAN_SNAPSHOT" > /etc/apt/sources.list.d/debian-snapshot.list
```

The snapshot timestamp must match the package versions in the Dockerfile. Record
the resulting image digest whether or not a snapshot is used.

## CI supply chain

The static CI is also pinned:

- `actions/checkout` and `actions/setup-python` are referenced by commit SHA with
  the release in a comment, not by a moving major tag.
- The runner is `ubuntu-24.04`, not `ubuntu-latest`.
- `PyYAML` is version- and hash-pinned in
  [.github/requirements-ci.txt](.github/requirements-ci.txt) and installed with
  `pip --require-hashes`.
- `scripts/check-git-history.sh` downloads a pinned Gitleaks release and verifies
  its SHA-256 before scanning all reachable history.

`scripts/check-supply-chain.py` enforces these pins. It parses the complete
logical Dockerfile `RUN` instruction, resolves each package version through its
`ARG`, and fails when no package specifications are found. It also fails on a
non-digest base or workload image, an action reference without a 40-character
commit SHA, `ubuntu-latest`, or a CI requirement without a version and hash.

Review and update these pins deliberately, for example with Dependabot or a
manual review of the new release and commit SHA. The CI checks are static: they
do not contact OpenShift, Let's Encrypt, Cloudflare, build the image, run a TLS
handshake, or force certificate rotation. A green run proves the repository
checks passed, not that the deployment was reproduced.

## Scope

These controls make the diagnostic image reproducible and auditable. They do
not make it a production service. The process still needs vulnerability
management, rebuild automation, registry retention, signature verification at
admission, and an application image to replace `openssl s_server`.
