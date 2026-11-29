# Low-Level Design (LLD): 3-Tier Application

## 1. Repository Layout
    versions.tf variables.tf main.tf security.tf data.tf compute.tf monitoring.tf outputs.tf
    modules/network/            VPC, subnets, routes, S3 endpoint
    templates/                  puller.sh.tftpl, app.sh.tftpl, web.sh.tftpl (user_data)
    app/server.py + vendor/     Python API (pymysql vendored)
    frontend/index.html         Static UI
    .github/workflows/terraform.yml   CI/CD

## 2. Variables
| Name | Default | Description |
|---|---|---|
| region | us-east-1 | AWS region |
| project_name / environment | three-tier / dev | Name prefix + tags |
| alert_email | required | SNS + Budget email |
| my_ip_cidr | required | Allowed source for HTTP |
| instance_type | t3.micro | Web and app instance size |
| db_instance_class | db.t3.micro | RDS class |
| monthly_budget_usd | 5 | Budget limit |

## 3. Network
VPC 10.0.0.0/16. Public subnets 10.0.0.0/24, 10.0.1.0/24 (route 0.0.0.0/0 -> IGW). Private subnets 10.0.10.0/24, 10.0.11.0/24 (local route only). S3 gateway endpoint attached to both route tables. No NAT.

## 4. Security Groups (chained)
| SG | Ingress | Egress |
|---|---|---|
| web | TCP 80 from `my_ip_cidr` | all |
| app | TCP 8080 from **web SG** | all |
| db | TCP 3306 from **app SG** | none defined |

## 5. IAM
| Role | Permissions |
|---|---|
| web | `AmazonSSMManagedInstanceCore`; `s3:GetObject` on `<bucket>/web/*` |
| app | `s3:GetObject` on `<bucket>/app/*` and `<bucket>/config/*` |
Each role has its own instance profile.

## 6. Data Tier
- RDS: engine mariadb 10.11, db.t3.micro, 20 GB gp2, encrypted, single-AZ, not public, backup retention 1 day, skip final snapshot, DB name `appdb`, user `appadmin`.
- Password: `random_password` (20 chars, alphanumeric).
- Subnet group: both private subnets.

Schema (created by the app on startup):
```sql
CREATE TABLE IF NOT EXISTS notes (
  id INT AUTO_INCREMENT PRIMARY KEY,
  text VARCHAR(255) NOT NULL,
  created TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
```

## 7. Release Bucket
Name `<name>-releases-<hex>`; public access blocked, versioning, SSE-S3, noncurrent versions expire after 14 days.
| Key | Content |
|---|---|
| `app/release.zip` | server.py + vendor/ |
| `web/release.zip` | frontend files |
| `config/app.env` | DB_HOST, DB_USER, DB_PASS, DB_NAME |
Zips are built by `archive_file`; `etag = output_md5` triggers re-upload on change.

## 8. App Tier Detail
- Instance in first private subnet, no public IP, IMDSv2, encrypted 8 GB gp3.
- systemd units: `app.service` (EnvironmentFile `/etc/app.env`, `python3 /opt/app/server.py`, Restart=always), `pull.service` + `pull.timer` (boot+5 s, every 60 s).
- Server: `ThreadingHTTPServer` on 0.0.0.0:8080; a connection per request (short-lived); retries DB for 30 x 10 s at startup; errors return JSON 500.

## 9. Web Tier Detail
- Instance in first public subnet; `nginx.conf` replaced: `listen 80 default_server`, `root /var/www/frontend`, `location /api/ { proxy_pass http://<app_private_ip>:8080; }`.
- Frontend is delivered by the same puller (no restart needed).

## 10. Deployment Algorithm (`puller.sh`)
1. `head-object` -> ETag. 2. If equal to `/var/lib/release-<prefix>`, exit.
3. Download zip, extract to `<dest>.new` (python zipfile). 4. Move current to `.old`, move `.new` into place (atomic rename).
5. Save ETag. 6. Run post hook (app: refetch `config/app.env`, `systemctl restart app`).

## 11. CI/CD (`.github/workflows/terraform.yml`)
Triggers: pull_request (fmt, init, validate, plan) and push to main (plus apply). AWS auth via GitHub OIDC role (`AWS_ROLE_ARN`); inputs via secrets `ALERT_EMAIL`, `MY_IP_CIDR`. Requires a remote S3 backend. `setup-cicd.sh` automates the prerequisites: state bucket, `tf-lock` table, OIDC provider, role `github-terraform-deploy`, GitHub repo and secrets, and patches `versions.tf` and the workflow region.

## 12. Monitoring
for_each alarms (5 min, 2 periods, SNS action): web-cpu, app-cpu, db-cpu (> 80%), db-disk (FreeStorageSpace < 2 GB). Budget: ACTUAL > 80% of limit.

## 13. Apply Order and Outputs
network -> bucket + zips -> SGs, IAM -> RDS -> config object -> app EC2 -> web EC2 (needs app IP) -> alarms, budget.
Outputs: `web_url`, `app_private_ip`, `db_endpoint`, `release_bucket`, `web_ssm_session`.

## 14. Failure Modes
| Failure | Behaviour |
|---|---|
| DB not ready at boot | API retries up to 5 min; `/api/health` returns 500 until ready |
| S3 unreachable | Puller exits non-zero; timer retries in 60 s; current version keeps running |
| App crash | systemd restarts it |
| Bad release | Previous version kept at `<dest>.old` (manual rollback) |
