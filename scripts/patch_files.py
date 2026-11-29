"""Patch versions.tf (S3 backend) and the GitHub workflow (region). Run from the project root.
Usage: python3 scripts/patch_files.py <state_bucket> <region>"""
import pathlib, re, sys

bucket, region = sys.argv[1], sys.argv[2]
block = f'''  backend "s3" {{
    bucket         = "{bucket}"
    key            = "3tier/terraform.tfstate"
    region         = "{region}"
    dynamodb_table = "tf-lock"
    encrypt        = true
  }}'''

p = pathlib.Path("versions.tf")
s = p.read_text()
if re.search(r'^[ \t]*backend "s3" \{', s, re.M):          # already active -> refresh values
    s = re.sub(r'^[ \t]*backend "s3" \{.*?^[ \t]*\}[ \t]*$', block, s, count=1, flags=re.M | re.S)
elif re.search(r'^[ \t]*#[ \t]*backend "s3"', s, re.M):    # commented placeholder -> activate
    s = re.sub(r'^[ \t]*#[ \t]*backend "s3".*$', block, s, count=1, flags=re.M)
else:                                                      # nothing found -> insert
    s = re.sub(r'(required_version[^\n]*\n)', r'\1' + block.replace('\\', '\\\\') + '\n', s, count=1)
p.write_text(s)

w = pathlib.Path(".github/workflows/terraform.yml")
if w.exists():
    t = w.read_text()
    t = re.sub(r'aws-region:\s*\S+', f'aws-region: {region}', t)
    if 'TF_VAR_region' in t:
        t = re.sub(r'TF_VAR_region:\s*\S+', f'TF_VAR_region: {region}', t)
    else:
        t = t.replace("env:\n", f"env:\n  TF_VAR_region: {region}\n", 1)
    w.write_text(t)
print("patched versions.tf and workflow for", bucket, region)
