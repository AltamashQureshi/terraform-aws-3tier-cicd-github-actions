#!/usr/bin/env bash
# One-shot CI/CD setup for the 3-tier project.
# Uses your already-configured AWS CLI. Creates: Terraform state bucket + lock table, GitHub OIDC provider,
# IAM role, GitHub repo (if missing), GitHub Actions secrets, patches files, and pushes the code.
# Run from Git Bash / WSL / Linux / macOS / AWS CloudShell. Needs: aws, git, terraform, curl, python3.
set -euo pipefail
cd "$(dirname "$0")"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
ask() { local v; if [ -n "${2:-}" ]; then read -r -p "$1 [$2]: " v; echo "${v:-$2}"; else read -r -p "$1: " v; echo "$v"; fi; }

for c in aws git terraform curl python3; do command -v "$c" >/dev/null || die "'$c' is not installed"; done
aws sts get-caller-identity >/dev/null 2>&1 || die "AWS CLI is not configured (run: aws configure)"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

cat <<'TXT'

GitHub no longer accepts account passwords for git or its API, so this script needs a
Personal Access Token (PAT) instead. Create one at: GitHub > Settings > Developer settings >
Personal access tokens > Tokens (classic) > Generate new token, with scopes:  repo  and  workflow
The token is typed hidden, kept only in memory, and never written to disk or to the git config.
TXT

say "Your details"
GH_USER_IN=$(ask "GitHub username")
read -r -s -p "GitHub Personal Access Token (hidden): " GH_TOKEN; echo
[ -n "$GH_USER_IN" ] && [ -n "$GH_TOKEN" ] || die "username and token are required"
GH_REPO=$(ask "Repository name" "aws-3tier-app")
DEF_REGION=$(aws configure get region 2>/dev/null || true)
REGION=$(ask "AWS region" "${DEF_REGION:-ap-south-1}")
ALERT_EMAIL=$(ask "Alert email (SNS + budget)")
DET_IP=$(curl -s https://checkip.amazonaws.com | tr -d '[:space:]' || true)
MY_IP=$(ask "Your public IP allowed to open the web page" "$DET_IP")
[ -n "$ALERT_EMAIL" ] && [ -n "$MY_IP" ] || die "email and IP are required"
MY_IP_CIDR="${MY_IP%%/*}/32"

say "Checking the GitHub token"
GH_USER=$(curl -s -H "Authorization: Bearer $GH_TOKEN" https://api.github.com/user |
  python3 -c "import sys,json; print(json.load(sys.stdin).get('login',''))")
[ -n "$GH_USER" ] || die "GitHub rejected the token (check it and its scopes)"
[ "$GH_USER" = "$GH_USER_IN" ] || echo "Note: token belongs to '$GH_USER'; using that as the repo owner."
echo "Authenticated as $GH_USER"

STATE_BUCKET="tfstate-${ACCOUNT_ID}-${REGION}"
ROLE_NAME="github-terraform-deploy"

say "AWS: Terraform state bucket ($STATE_BUCKET)"
if aws s3api head-bucket --bucket "$STATE_BUCKET" 2>/dev/null; then echo "already exists"; else
  if [ "$REGION" = "us-east-1" ]; then aws s3api create-bucket --bucket "$STATE_BUCKET" --region "$REGION" >/dev/null
  else aws s3api create-bucket --bucket "$STATE_BUCKET" --region "$REGION" --create-bucket-configuration LocationConstraint="$REGION" >/dev/null; fi
fi
aws s3api put-bucket-versioning --bucket "$STATE_BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$STATE_BUCKET" --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket "$STATE_BUCKET" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

say "AWS: DynamoDB lock table (tf-lock)"
if aws dynamodb describe-table --table-name tf-lock --region "$REGION" >/dev/null 2>&1; then echo "already exists"; else
  aws dynamodb create-table --table-name tf-lock --region "$REGION" \
    --attribute-definitions AttributeName=LockID,AttributeType=S --key-schema AttributeName=LockID,KeyType=HASH \
    --provisioned-throughput ReadCapacityUnits=1,WriteCapacityUnits=1 >/dev/null
  aws dynamodb wait table-exists --table-name tf-lock --region "$REGION"
fi

say "AWS: GitHub OIDC provider"
OIDC_ARN=$(aws iam list-open-id-connect-providers --query "OpenIDConnectProviderList[?contains(Arn,'token.actions.githubusercontent.com')].Arn" --output text)
if [ -z "$OIDC_ARN" ] || [ "$OIDC_ARN" = "None" ]; then
  OIDC_ARN=$(aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 \
    --query OpenIDConnectProviderArn --output text)
else echo "already exists"; fi

say "AWS: IAM role ($ROLE_NAME)"
TRUST=$(mktemp)
cat > "$TRUST" <<JSON
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Federated":"$OIDC_ARN"},
"Action":"sts:AssumeRoleWithWebIdentity","Condition":{
"StringEquals":{"token.actions.githubusercontent.com:aud":"sts.amazonaws.com"},
"StringLike":{"token.actions.githubusercontent.com:sub":"repo:${GH_USER}/${GH_REPO}:*"}}}]}
JSON
if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name "$ROLE_NAME" --policy-document "file://$TRUST"; echo "updated trust policy"
else
  aws iam create-role --role-name "$ROLE_NAME" --assume-role-policy-document "file://$TRUST" >/dev/null
fi
rm -f "$TRUST"
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn arn:aws:iam::aws:policy/AdministratorAccess
ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)
echo "Role: $ROLE_ARN   (AdministratorAccess is for the demo; scope it down for production)"

say "Local project: backend, workflow, tfvars"
python3 scripts/patch_files.py "$STATE_BUCKET" "$REGION"
[ -f terraform.tfvars ] && cp terraform.tfvars terraform.tfvars.bak
printf 'alert_email = "%s"\nmy_ip_cidr  = "%s"\nregion      = "%s"\n' "$ALERT_EMAIL" "$MY_IP_CIDR" "$REGION" > terraform.tfvars
terraform fmt -recursive >/dev/null
terraform init -input=false -migrate-state -force-copy
terraform validate

say "GitHub: repository"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $GH_TOKEN" "https://api.github.com/repos/$GH_USER/$GH_REPO")
if [ "$CODE" = "404" ]; then
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
    -d "{\"name\":\"$GH_REPO\",\"private\":true}" https://api.github.com/user/repos)
  [ "$CODE" = "201" ] || die "could not create repo (HTTP $CODE); check the token has the 'repo' scope"
  echo "created private repo $GH_USER/$GH_REPO"
elif [ "$CODE" = "200" ]; then echo "repo already exists"; else die "GitHub API returned HTTP $CODE"; fi

say "GitHub: Actions secrets"
python3 -c "import nacl" 2>/dev/null || pip3 install --user --quiet pynacl 2>/dev/null || pip3 install --quiet --break-system-packages pynacl
GH_TOKEN="$GH_TOKEN" SECRETS_JSON="{\"AWS_ROLE_ARN\":\"$ROLE_ARN\",\"ALERT_EMAIL\":\"$ALERT_EMAIL\",\"MY_IP_CIDR\":\"$MY_IP_CIDR\"}" \
  python3 scripts/github_secrets.py "$GH_USER" "$GH_REPO"

say "Git commit"
[ -d .git ] || git init -q
git config user.name >/dev/null 2>&1 || git config user.name "$GH_USER"
git config user.email >/dev/null 2>&1 || git config user.email "${GH_USER}@users.noreply.github.com"
git add -A
git diff --cached --quiet || git commit -q -m "3-tier app with CI/CD"
git branch -M main
git remote remove origin 2>/dev/null || true
git remote add origin "https://github.com/${GH_USER}/${GH_REPO}.git"

echo
echo "Pushing to main starts the pipeline, which runs 'terraform apply' and BUILDS the whole stack (about 10 min)."
GO=$(ask "Push to main now? (y/N)" "N")
if [[ "$GO" =~ ^[Yy]$ ]]; then
  ASKPASS=$(mktemp); chmod 700 "$ASKPASS"; trap 'rm -f "$ASKPASS"' EXIT
  printf '#!/bin/sh\ncase "$1" in Username*) echo "$GHU";; *) echo "$GHT";; esac\n' > "$ASKPASS"
  GIT_ASKPASS="$ASKPASS" GIT_TERMINAL_PROMPT=0 GHU="$GH_USER" GHT="$GH_TOKEN" git push -u origin main
  say "Done. Watch the run: https://github.com/${GH_USER}/${GH_REPO}/actions"
else
  say "Setup finished; nothing pushed. When ready: git push -u origin main  (needs your token as the password)"
fi
echo "After the run: terraform output web_url   (state is now shared in S3)"
