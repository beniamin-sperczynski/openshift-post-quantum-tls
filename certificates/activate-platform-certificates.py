"""Run on bastion after production issuance. Preserves config and client trust."""
import base64
import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

os.umask(0o077)
root = Path('/home/admin/certificate-rollout')
kube = Path('/home/admin/.kube/config')
base = ['oc', '--kubeconfig=' + str(kube), '--request-timeout=30s']
def oc(*args):
    return subprocess.check_output(base + list(args), text=True)
def get(*args):
    return json.loads(oc(*args, '-o', 'json'))
for ns, name in [('openshift-config', 'api-letsencrypt'), ('openshift-ingress', 'ingress-letsencrypt')]:
    cert = get('-n', ns, 'get', 'certificate', name)
    if not any(c['type'] == 'Ready' and c['status'] == 'True' for c in cert.get('status', {}).get('conditions', [])):
        sys.exit(name + ' is not Ready; aborting')

mode = sys.argv[1]
if mode == 'inspect':
    for ns, name, hostname in [('openshift-config', 'api-letsencrypt', 'api.demo.redhat.consulting'),
                              ('openshift-ingress', 'ingress-letsencrypt', 'console-openshift-console.apps.demo.redhat.consulting')]:
        encoded = oc('-n', ns, 'get', 'secret', name, '-o', 'jsonpath={.data.tls\\.crt}')
        chain = root / (name + '-public-chain.pem')
        chain.write_bytes(base64.b64decode(encoded))
        subprocess.run(['openssl', 'verify', '-CAfile', '/etc/pki/tls/certs/ca-bundle.crt',
                        '-untrusted', str(chain), '-purpose', 'sslserver', '-verify_hostname', hostname, str(chain)], check=True)
        subprocess.run(['openssl', 'x509', '-in', str(chain), '-noout', '-subject', '-issuer', '-dates', '-fingerprint', '-sha256'], check=True)
elif mode == 'prepare':
    backup = root / ('before-switch-' + datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
    backup.mkdir(mode=0o700)
    for kind, name, extra, filename in [('apiserver', 'cluster', [], 'apiserver.json'),
            ('ingresscontroller', 'default', ['-n', 'openshift-ingress-operator'], 'ingresscontroller.json')]:
        (backup / filename).write_text(json.dumps(get(*extra, 'get', kind, name), indent=2))
    # This backup contains credentials and must stay on the bastion.
    shutil.copyfile(kube, backup / 'kubeconfig.private')
    os.chmod(backup / 'kubeconfig.private', 0o600)
    # Keep both the original CA and public roots so oc works during and after rollout.
    cfg = get('config', 'view', '--minify', '--raw')
    cluster = cfg['clusters'][0]
    ca = cluster['cluster']
    old = base64.b64decode(ca['certificate-authority-data']) if ca.get('certificate-authority-data') else b''
    if not old and ca.get('certificate-authority'):
        ca_path = Path(ca['certificate-authority'])
        old = (ca_path if ca_path.is_absolute() else kube.parent / ca_path).read_bytes()
    # Existing admin kubeconfigs can use insecure-skip-tls-verify with no CA.
    # Retain trust in the signer saved during the authenticated initial capture.
    old += b'\n' + Path('/home/admin/baseline-20261205T104913Z/api.demo.redhat.consulting-cert-2.pem').read_bytes()
    combined = root / 'client-ca-bundle.pem'
    combined.write_bytes(old + b'\n' + Path('/etc/pki/tls/certs/ca-bundle.crt').read_bytes())
    oc('config', 'set-cluster', cluster['name'], '--certificate-authority=' + str(combined), '--embed-certs=true')
    print('Backups saved on bastion:', backup)
    print('Bastion kubeconfig trust now includes original CA and system public roots.')
elif mode == 'api':
    obj = get('get', 'apiserver', 'cluster')
    serving = obj['spec'].get('servingCerts', {})
    entries = serving.get('namedCertificates', [])
    target = 'api.demo.redhat.consulting'
    if any(target in x.get('names', []) for x in entries):
        sys.exit('API named certificate already configured; inspect before replacing.')
    serving['namedCertificates'] = entries + [{'names': [target], 'servingCertificate': {'name': 'api-letsencrypt'}}]
    patch = [{'op': 'test', 'path': '/metadata/resourceVersion', 'value': obj['metadata']['resourceVersion']},
             {'op': 'add', 'path': '/spec/servingCerts', 'value': serving}]
    print(oc('patch', 'apiserver', 'cluster', '--type=json', '-p', json.dumps(patch)))
elif mode == 'ingress':
    print(oc('-n', 'openshift-ingress-operator', 'patch', 'ingresscontroller', 'default', '--type=merge',
             '-p', json.dumps({'spec': {'defaultCertificate': {'name': 'ingress-letsencrypt'}}})))
else:
    sys.exit('Use inspect, prepare, api, or ingress')
