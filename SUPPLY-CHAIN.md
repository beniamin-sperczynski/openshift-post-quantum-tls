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

## Scope

These controls make the diagnostic image reproducible and auditable. They do
not make it a production service. The process still needs vulnerability
management, rebuild automation, registry retention, signature verification at
admission, and an application image to replace `openssl s_server`.
