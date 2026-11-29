"""Create/update GitHub Actions repository secrets (encrypted with the repo's public key).
Reads GH_TOKEN and SECRETS_JSON from the environment (never from argv, so nothing shows in `ps`).
Usage: python3 scripts/github_secrets.py <owner> <repo>"""
import base64, json, os, sys, urllib.request
from nacl import encoding, public

owner, repo = sys.argv[1], sys.argv[2]
token, secrets = os.environ["GH_TOKEN"], json.loads(os.environ["SECRETS_JSON"])
base = f"https://api.github.com/repos/{owner}/{repo}/actions/secrets"

def call(url, method="GET", body=None):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None, headers={
        "Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28", "Content-Type": "application/json"})
    with urllib.request.urlopen(req) as r:
        raw = r.read()
        return json.loads(raw) if raw else {}

def encrypt(pub_key_b64, value):
    box = public.SealedBox(public.PublicKey(pub_key_b64.encode(), encoding.Base64Encoder()))
    return base64.b64encode(box.encrypt(value.encode())).decode()

key = call(f"{base}/public-key")
for name, value in secrets.items():
    call(f"{base}/{name}", "PUT", {"encrypted_value": encrypt(key["key"], value), "key_id": key["key_id"]})
    print("secret set:", name)
