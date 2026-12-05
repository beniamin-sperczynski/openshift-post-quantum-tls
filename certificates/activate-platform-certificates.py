#!/usr/bin/env python3
"""Inspect, prepare, activate, or roll back the public platform certificates.

The script is intentionally conservative:

* ``inspect`` proves the two cert-manager Certificates are Ready and that the
  public chains verify against a local trust store.
* ``prepare`` records a rollback copy of the APIServer and IngressController and
  widens the bastion client trust so ``oc`` works during the switch.
* ``activate`` installs the API named certificate and the ingress default
  certificate. It replaces an existing entry for the same host instead of
  refusing or duplicating it.
* ``rollback`` restores only the fields this tool changes.

Nothing is written outside ``--workdir`` except the local kubeconfig trust when
``prepare`` runs without ``--dry-run``. No private key is read or copied.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

DEFAULT_API_HOST = "api.demo.redhat.consulting"
DEFAULT_APPS_DOMAIN = "apps.demo.redhat.consulting"
DEFAULT_CAFILE = "/etc/pki/tls/certs/ca-bundle.crt"


def parse_args(argv: list[str]) -> argparse.Namespace:
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--kubeconfig", default=os.environ.get("KUBECONFIG"))
    common.add_argument("--api-host", default=os.environ.get("API_HOST", DEFAULT_API_HOST))
    common.add_argument(
        "--apps-domain", default=os.environ.get("APPS_DOMAIN", DEFAULT_APPS_DOMAIN)
    )
    common.add_argument(
        "--ingress-host",
        default=os.environ.get(
            "INGRESS_HOST",
            "console-openshift-console."
            + os.environ.get("APPS_DOMAIN", DEFAULT_APPS_DOMAIN),
        ),
    )
    common.add_argument(
        "--api-namespace", default=os.environ.get("API_NAMESPACE", "openshift-config")
    )
    common.add_argument(
        "--api-certificate",
        default=os.environ.get("API_CERTIFICATE", "api-letsencrypt"),
    )
    common.add_argument(
        "--api-secret",
        default=os.environ.get("API_SECRET"),
        help="Secret name; defaults to the Certificate spec.secretName.",
    )
    common.add_argument(
        "--ingress-namespace",
        default=os.environ.get("INGRESS_NAMESPACE", "openshift-ingress"),
    )
    common.add_argument(
        "--ingress-certificate",
        default=os.environ.get("INGRESS_CERTIFICATE", "ingress-letsencrypt"),
    )
    common.add_argument(
        "--ingress-secret",
        default=os.environ.get("INGRESS_SECRET"),
        help="Secret name; defaults to the Certificate spec.secretName.",
    )
    common.add_argument(
        "--ingress-operator-namespace",
        default=os.environ.get("INGRESS_OPERATOR_NAMESPACE", "openshift-ingress-operator"),
    )
    common.add_argument(
        "--cafile", default=os.environ.get("CAFILE", DEFAULT_CAFILE)
    )
    common.add_argument(
        "--extra-ca",
        action="append",
        default=[],
        help="PEM file to append to the bastion client trust bundle (repeatable).",
    )
    common.add_argument(
        "--workdir",
        default=os.environ.get("WORKDIR", "certificate-rollout"),
        help="Directory for public chains and backups.",
    )
    common.add_argument("--dry-run", action="store_true")

    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("inspect", parents=[common], help="verify the issued chains")
    sub.add_parser("prepare", parents=[common], help="save rollback state and client trust")
    sub.add_parser("activate", parents=[common], help="install named and default certificates")
    rollback = sub.add_parser("rollback", parents=[common], help="restore the saved fields")
    rollback.add_argument(
        "--backup",
        required=True,
        help="Path to the backup directory created by the prepare command.",
    )
    return parser.parse_args(argv)


class Admin:
    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.base = ["oc"]
        if args.kubeconfig:
            self.base += ["--kubeconfig=" + str(Path(args.kubeconfig).expanduser())]
        self.base += ["--request-timeout=30s"]

    def oc(self, *args: str) -> str:
        return subprocess.check_output(self.base + list(args), text=True)

    def get(self, *args: str) -> dict:
        return json.loads(self.oc(*args, "-o", "json"))

    def run(self, *args: str) -> None:
        if self.args.dry_run:
            print("dry-run:", " ".join(self.base + list(args)))
        else:
            subprocess.run(self.base + list(args), check=True)


def utc_stamp() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def certificate_ready(admin: Admin, namespace: str, name: str) -> dict:
    cert = admin.get("-n", namespace, "get", "certificate", name)
    conditions = cert.get("status", {}).get("conditions", [])
    if not any(c.get("type") == "Ready" and c.get("status") == "True" for c in conditions):
        raise SystemExit(f"{namespace}/{name} is not Ready; refusing to continue")
    return cert


def secret_name(certificate: dict, override: str | None) -> str:
    if override:
        return override
    name = (certificate.get("spec") or {}).get("secretName")
    if not name:
        raise SystemExit("Certificate has no spec.secretName; pass --api-secret or --ingress-secret")
    return name


def write_chain(admin: Admin, namespace: str, name: str, destination: Path) -> Path:
    encoded = admin.oc("-n", namespace, "get", "secret", name, "-o", "jsonpath={.data.tls\\.crt}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(base64.b64decode(encoded))
    return destination


def verify_chain(chain: Path, hostname: str, cafile: str) -> None:
    subprocess.run(
        [
            "openssl",
            "verify",
            "-CAfile",
            cafile,
            "-untrusted",
            str(chain),
            "-purpose",
            "sslserver",
            "-verify_hostname",
            hostname,
            str(chain),
        ],
        check=True,
    )
    subprocess.run(
        [
            "openssl",
            "x509",
            "-in",
            str(chain),
            "-noout",
            "-subject",
            "-issuer",
            "-dates",
            "-fingerprint",
            "-sha256",
        ],
        check=True,
    )


def command_inspect(admin: Admin) -> None:
    args = admin.args
    workdir = Path(args.workdir).expanduser()
    api_cert = certificate_ready(admin, args.api_namespace, args.api_certificate)
    ingress_cert = certificate_ready(admin, args.ingress_namespace, args.ingress_certificate)

    chain_dir = workdir / "public-chains"
    api_chain = write_chain(
        admin,
        args.api_namespace,
        secret_name(api_cert, args.api_secret),
        chain_dir / "api.pem",
    )
    ingress_chain = write_chain(
        admin,
        args.ingress_namespace,
        secret_name(ingress_cert, args.ingress_secret),
        chain_dir / "ingress.pem",
    )
    verify_chain(api_chain, args.api_host, args.cafile)
    verify_chain(ingress_chain, args.ingress_host, args.cafile)
    print("Both certificates are Ready and their public chains verify.")


def command_prepare(admin: Admin) -> None:
    args = admin.args
    workdir = Path(args.workdir).expanduser()
    backup = workdir / ("before-switch-" + utc_stamp())
    if args.dry_run:
        print(f"dry-run: would create backup directory {backup}")
    else:
        backup.mkdir(mode=0o700, parents=True)

    objects = [
        (["get", "apiserver", "cluster"], "apiserver.json"),
        (
            ["-n", args.ingress_operator_namespace, "get", "ingresscontroller", "default"],
            "ingresscontroller.json",
        ),
    ]
    for command, filename in objects:
        payload = json.dumps(admin.get(*command), indent=2)
        if args.dry_run:
            print(f"dry-run: would save {filename}")
        else:
            (backup / filename).write_text(payload)

    kubeconfig = Path(args.kubeconfig).expanduser() if args.kubeconfig else Path(
        os.environ.get("KUBECONFIG", "~/.kube/config")
    ).expanduser()
    if kubeconfig.is_file():
        if args.dry_run:
            print(f"dry-run: would save a private copy of {kubeconfig}")
        else:
            shutil.copyfile(kubeconfig, backup / "kubeconfig.private")
            os.chmod(backup / "kubeconfig.private", 0o600)
    else:
        print(f"warning: kubeconfig not found at {kubeconfig}; no private copy saved.", file=sys.stderr)

    bundle = workdir / "client-ca-bundle.pem"
    if args.dry_run:
        print(f"dry-run: would rebuild {bundle} from the current cluster CA, extra CAs, and {args.cafile}")
        print("dry-run: would run oc config set-cluster ... --embed-certs=true")
        return

    config = admin.get("config", "view", "--minify", "--raw")
    cluster = config["clusters"][0]
    cluster_ca = cluster["cluster"].get("certificate-authority-data")
    pieces: list[bytes] = []
    if cluster_ca:
        pieces.append(base64.b64decode(cluster_ca))
    else:
        ca_path = cluster["cluster"].get("certificate-authority")
        if ca_path:
            path = Path(ca_path)
            if not path.is_absolute():
                path = kubeconfig.parent / path
            pieces.append(path.read_bytes())

    for extra in args.extra_ca:
        pieces.append(Path(extra).expanduser().read_bytes())

    cafile = Path(args.cafile)
    if cafile.is_file():
        pieces.append(cafile.read_bytes())
    else:
        print(f"warning: {cafile} is not readable; client trust may be incomplete.", file=sys.stderr)

    bundle.parent.mkdir(parents=True, exist_ok=True)
    bundle.write_bytes(b"\n".join(pieces) + b"\n")
    admin.run(
        "config",
        "set-cluster",
        cluster["name"],
        "--certificate-authority=" + str(bundle),
        "--embed-certs=true",
    )
    print(f"Backups saved to {backup}")
    print("Bastion client trust now includes the original cluster CA and the public roots.")


def api_named_entry(apiserver: dict, host: str) -> tuple[list[dict], dict | None]:
    serving = apiserver.get("spec", {}).get("servingCerts", {})
    entries = list(serving.get("namedCertificates") or [])
    for entry in entries:
        if host in (entry.get("names") or []):
            return entries, entry
    return entries, None


def named_certificates_patch(apiserver: dict, entries: list[dict]) -> list[dict]:
    test = {
        "op": "test",
        "path": "/metadata/resourceVersion",
        "value": apiserver["metadata"]["resourceVersion"],
    }
    if "servingCerts" in (apiserver.get("spec") or {}):
        return [
            test,
            {"op": "add", "path": "/spec/servingCerts/namedCertificates", "value": entries},
        ]
    return [
        test,
        {"op": "add", "path": "/spec/servingCerts", "value": {"namedCertificates": entries}},
    ]


def command_activate(admin: Admin) -> None:
    args = admin.args
    api_cert = certificate_ready(admin, args.api_namespace, args.api_certificate)
    ingress_cert = certificate_ready(admin, args.ingress_namespace, args.ingress_certificate)
    api_secret = secret_name(api_cert, args.api_secret)
    ingress_secret = secret_name(ingress_cert, args.ingress_secret)

    apiserver = admin.get("get", "apiserver", "cluster")
    entries, existing = api_named_entry(apiserver, args.api_host)
    if existing is not None:
        existing["servingCertificate"] = {"name": api_secret}
        action = f"replace the existing named certificate entry for {args.api_host}"
    else:
        entries.append(
            {
                "names": [args.api_host],
                "servingCertificate": {"name": api_secret},
            }
        )
        action = f"add a named certificate entry for {args.api_host}"

    patch = named_certificates_patch(apiserver, entries)
    print(f"Will {action}.")
    if args.dry_run:
        print(json.dumps(patch, indent=2))
    else:
        admin.oc("patch", "apiserver", "cluster", "--type=json", "-p", json.dumps(patch))

    ingress = admin.get(
        "-n", args.ingress_operator_namespace, "get", "ingresscontroller", "default"
    )
    current = (ingress.get("spec", {}).get("defaultCertificate") or {}).get("name")
    if current and current != ingress_secret:
        print(f"Replacing ingress default certificate {current} with {ingress_secret}.")
    ingress_patch = {"spec": {"defaultCertificate": {"name": ingress_secret}}}
    if args.dry_run:
        print(json.dumps({"ingresscontroller": ingress_patch}, indent=2))
    else:
        admin.oc(
            "-n",
            args.ingress_operator_namespace,
            "patch",
            "ingresscontroller",
            "default",
            "--type=merge",
            "-p",
            json.dumps(ingress_patch),
        )
    if args.dry_run:
        print("Dry run complete; no changes submitted.")
    else:
        print("Activation submitted. Watch the kube-apiserver and ingress rollouts before verifying.")


def command_rollback(admin: Admin) -> None:
    args = admin.args
    backup = Path(args.backup).expanduser()
    previous_api = json.loads((backup / "apiserver.json").read_text())
    previous_ingress = json.loads((backup / "ingresscontroller.json").read_text())

    _, previous_entry = api_named_entry(previous_api, args.api_host)
    current = admin.get("get", "apiserver", "cluster")
    entries, _ = api_named_entry(current, args.api_host)
    entries = [
        entry for entry in entries if args.api_host not in (entry.get("names") or [])
    ]
    if previous_entry is not None:
        entries.append(previous_entry)
    patch = named_certificates_patch(current, entries)
    if args.dry_run:
        print(json.dumps({"apiserver": patch}, indent=2))
    else:
        admin.oc("patch", "apiserver", "cluster", "--type=json", "-p", json.dumps(patch))

    previous_default = previous_ingress.get("spec", {}).get("defaultCertificate")
    ingress_patch = {"spec": {"defaultCertificate": previous_default or None}}
    if args.dry_run:
        print(json.dumps({"ingresscontroller": ingress_patch}, indent=2))
    else:
        admin.oc(
            "-n",
            args.ingress_operator_namespace,
            "patch",
            "ingresscontroller",
            "default",
            "--type=merge",
            "-p",
            json.dumps(ingress_patch),
        )
    if args.dry_run:
        print("Dry run complete; no changes submitted.")
    else:
        print("Rollback submitted. Watch the operator rollouts and check access again.")


def main(argv: list[str]) -> int:
    os.umask(0o077)
    args = parse_args(argv)
    admin = Admin(args)
    commands = {
        "inspect": command_inspect,
        "prepare": command_prepare,
        "activate": command_activate,
        "rollback": command_rollback,
    }
    commands[args.command](admin)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
