<div align="center">

# 3-Tier Application on AWS Free Tier

**Web, app and data tiers with network isolation, pull-based deployment from S3 and a GitHub Actions CI/CD pipeline, all in Terraform.**

![Terraform](https://img.shields.io/badge/Terraform-%E2%89%A51.5-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-Free%20Tier-FF9900?logo=amazonaws&logoColor=white)
![RDS](https://img.shields.io/badge/RDS-MariaDB%2010.11-003545?logo=mariadb&logoColor=white)
![CI/CD](https://img.shields.io/badge/CI%2FCD-GitHub%20Actions%20%2B%20OIDC-2088FF?logo=githubactions&logoColor=white)
![Resources](https://img.shields.io/badge/Resources-44-blue)
![Budget](https://img.shields.io/badge/Budget%20alert-%245-success)

</div>

---

## Table of Contents
1. [Overview](#overview)
2. [Architecture](#architecture)
3. [Features](#features)
4. [Tech Stack](#tech-stack)
5. [Project Structure](#project-structure)
6. [Prerequisites](#prerequisites)
7. [Quick Start](#quick-start)
8. [CI/CD Setup in One Command](#cicd-setup-in-one-command)
9. [Configuration](#configuration)
10. [How Deployment Works](#how-deployment-works)
11. [API Reference](#api-reference)
12. [Security](#security)
13. [Cost and Free Tier Notes](#cost-and-free-tier-notes)
14. [Monitoring and Alerts](#monitoring-and-alerts)
15. [Design Decisions](#design-decisions)
16. [Troubleshooting](#troubleshooting)
17. [Screenshots](#screenshots)
18. [Documentation](#documentation)
19. [Roadmap](#roadmap)
20. [Cleanup](#cleanup)

## Overview
A classic web / app / data architecture with strict tier-to-tier security, built with only Free Tier resources. `terraform apply` creates **44 resources** and ships the application code too: no SSH, no manual deploy step.

| Tier | Component | Subnet | Exposure |
|---|---|---|---|
| **Web** | EC2 + nginx (static frontend and reverse proxy) | Public | HTTP 80 from allowed IP only |
| **App** | EC2 + Python HTTP API on :8080 | Private, no public IP | Only from the web security group |
| **Data** | RDS MariaDB 10.11, db.t3.micro, 20 GB | Private | Only from the app security group |
| **Delivery** | Private S3 release bucket | n/a | IAM-restricted |

## Architecture
```mermaid
flowchart LR
  user([You - allowed IP]) -->|HTTP 80| web
  subgraph VPC["VPC 10.0.0.0/16 (2 AZ)"]
    subgraph PUB["Public subnets"]
      web["Web tier<br/>nginx EC2"]
    end
    subgraph PRIV["Private subnets (no NAT)"]
      app["App tier<br/>Python API EC2 :8080"]
      db[("Data tier<br/>RDS MariaDB")]
    end
    s3e[S3 Gateway Endpoint]
  end
  web -->|"/api (SG web to app)"| app
  app -->|"3306 (SG app to db)"| db
  rel[("S3 release bucket")]
  web -. "poll every 60s" .-> rel
  app -. "poll every 60s via endpoint" .-> rel
  cw[CloudWatch alarms] --> sns[SNS email]
  bud[AWS Budget] --> sns
```
More diagrams: [docs/architecture.md](docs/architecture.md) | SVGs: [architecture](docs/diagrams/architecture.svg), [deployment flow](docs/diagrams/deployment-flow.svg)

## Features
- **Three isolated tiers** with security-group chaining (web -> app -> db), no public DB, no SSH
- **Pull-based continuous delivery**: Terraform zips `app/` and `frontend/`, uploads to S3, every instance polls and hot-swaps releases (live in about 1 minute, no instance replacement)
- **CI/CD** with GitHub Actions and **OIDC** (no static AWS keys)
- **One-command bootstrap** (`setup-cicd.sh`): state bucket, lock table, OIDC role, GitHub repo and secrets
- **Observability**: CloudWatch alarms for web/app/DB CPU and DB free storage, SNS email, `/api/health` checks the database
- **Cost control**: $5 AWS Budget, no NAT, no ALB, single-AZ RDS
- **Encrypted** RDS, EBS and S3; IMDSv2 enforced; per-tier least-privilege IAM

## Tech Stack
| Area | Technology |
|---|---|
| IaC | Terraform >= 1.5, providers `aws ~> 5.0`, `random ~> 3.5`, `archive ~> 2.4` |
| Web | nginx on Amazon Linux 2023 |
| App | Python 3 (`http.server`), vendored `pymysql` (no internet needed) |
| Data | RDS MariaDB 10.11 |
| CI/CD | GitHub Actions, OIDC, S3 backend + DynamoDB lock |
| Ops | CloudWatch, SNS, AWS Budgets |

## Project Structure
```
aws-3tier-app/
├── .github/workflows/terraform.yml   # CI/CD pipeline
├── main.tf  compute.tf  data.tf  security.tf  monitoring.tf
├── variables.tf  outputs.tf  versions.tf
├── terraform.tfvars.example
├── app/                              # Python API (+ vendored pymysql)
├── frontend/index.html               # 3-Tier Notes UI
├── templates/                        # user-data scripts (web, app, puller)
├── modules/network/                  # VPC, subnets, IGW, routes, S3 endpoint
├── scripts/                          # helper scripts for setup-cicd.sh
├── setup-cicd.sh                     # one-command CI/CD bootstrap
├── docs/                             # HLD, LLD, API, OpenAPI, diagrams, design document
└── snap/                             # deployment screenshots
```

## Prerequisites
| Requirement | Notes |
|---|---|
| Terraform | `>= 1.5.0` |
| AWS CLI | configured with permissions for EC2, RDS, VPC, S3, IAM, SNS, CloudWatch, Budgets |
| Your public IP | CIDR form, e.g. `203.0.113.10/32` |
| For CI/CD script | `git`, `curl`, `python3`, a GitHub account and a classic PAT (`repo` + `workflow`) |

## Quick Start
```bash
cp terraform.tfvars.example terraform.tfvars   # set alert_email + my_ip_cidr
terraform init
terraform apply
# wait about 5 minutes (RDS creation), then:
terraform output web_url
```
Open the URL from your allowed IP, add a few notes, and confirm the SNS subscription email.

## CI/CD Setup in One Command
Needs the AWS CLI configured, plus git, terraform, curl and python3 (Git Bash, WSL, Linux, macOS or AWS CloudShell).

```bash
chmod +x setup-cicd.sh
./setup-cicd.sh
```
It asks for your GitHub username, a Personal Access Token (classic, `repo` + `workflow` scopes), repo name, region, alert email and IP, then:

1. Creates the Terraform state bucket and DynamoDB lock table (`tf-lock`)
2. Creates the GitHub OIDC provider and IAM role
3. Creates the GitHub repo and Actions secrets
4. Patches `versions.tf` and the workflow
5. (If you confirm) pushes to `main`, which runs the pipeline and builds the stack

The token is kept only in memory and the script is safe to re-run.

**Pipeline:** `fmt -check` -> `init` -> `validate` -> `plan` -> `apply` (apply runs only on push to `main`).

## Configuration
| Variable | Default | Description |
|---|---|---|
| `alert_email` | required | SNS alarm and budget email |
| `my_ip_cidr` | required | IP allowed to reach the web tier |
| `region` | `us-east-1` | AWS region |
| `project_name` | `three-tier` | Resource name prefix |
| `environment` | `dev` | Environment tag |
| `instance_type` | `t3.micro` | Use `t2.micro` where t3 is not Free Tier eligible |
| `db_instance_class` | `db.t3.micro` | RDS instance class |
| `monthly_budget_usd` | `5` | Budget limit; alert at 80% |

**Outputs:** `web_url`, `app_private_ip`, `db_endpoint`, `release_bucket`, `web_ssm_session`

## How Deployment Works
1. `terraform apply` packages `app/` and `frontend/` into zip files and uploads them to the private S3 release bucket.
2. A **systemd timer** on each instance checks the object's ETag every 60 seconds.
3. On change, the instance downloads the release, swaps it atomically and restarts the service.
4. The app tier needs no inbound access, SSH or SSM: it reaches S3 through the free gateway endpoint.

Edit code -> `terraform apply` (or push to `main`) -> live in about 1 minute, no instance replacement.

## API Reference
Base URL: `terraform output -raw web_url` (nginx proxies `/api/*` to the app tier) | Auth: none (access limited by security group) | Spec: [openapi.yaml](docs/openapi.yaml)

| Method | Path | Description | Success | Errors |
|---|---|---|---|---|
| `GET` | `/api/health` | App and database check | `200 {"status":"ok","db":"up"}` | `500` DB unreachable |
| `GET` | `/api/notes` | Latest 20 notes, newest first | `200` | `500` |
| `POST` | `/api/notes` | Create a note (max 255 chars) | `201 {"ok":true}` | `400` missing text, `500` |
| `GET` | `/` | Static frontend | `200` | `502/504` app tier unreachable |

```bash
WEB=$(terraform output -raw web_url)
curl "$WEB/api/health"
curl -X POST "$WEB/api/notes" -H "Content-Type: application/json" -d '{"text":"hello"}'
curl "$WEB/api/notes"
```
Full details: [docs/API.md](docs/API.md)

## Security
| Control | Implementation |
|---|---|
| Tier isolation | SG chaining: web (80 from your IP) -> app (8080 from web SG) -> db (3306 from app SG) |
| No public DB | RDS in private subnets, `publicly_accessible = false` |
| No SSH | Web via SSM; app tier self-manages via S3 |
| Encryption | RDS, EBS and S3 encrypted at rest |
| Metadata | IMDSv2 enforced |
| IAM | One least-privilege role per tier |
| CI/CD auth | GitHub OIDC, no long-lived AWS keys |
| DB password | Generated by `random_password` (20 chars) |

> **Trade-off:** DB credentials live in an encrypted private S3 object (and Terraform state). For production use Secrets Manager with a VPC endpoint.

## Cost and Free Tier Notes
- Two `t3.micro` instances share the **750 hrs/month**: run about 15 days max, or destroy after demos
- No NAT gateway, no ALB, single-AZ RDS (20 GB), 8 GB gp3 volumes
- $5 monthly budget with alert at 80%
- The app tier has no SSM (would need paid interface endpoints)

## Monitoring and Alerts
| Alarm | Condition | Action |
|---|---|---|
| `web-cpu` | EC2 CPU > 80% | SNS email |
| `app-cpu` | EC2 CPU > 80% | SNS email |
| `db-cpu` | RDS CPU > 80% | SNS email |
| `db-disk` | RDS free storage < 2 GB | SNS email |
| Budget | 80% of $5 | SNS email |

## Design Decisions
| Decision | Rationale | Trade-off |
|---|---|---|
| nginx EC2 instead of ALB | ALB is not reliably free | Single entry point, no auto scaling |
| No NAT gateway | Saves about $32/month | Dependencies vendored; S3 via endpoint |
| Pull-based deploy via S3 | Works for private instances without NAT/SSM | Up to 60 s delay; no health-gated rollback |
| MariaDB over PostgreSQL | Pure-Python `pymysql` works with native auth | Fewer engine features |
| SG-to-SG rules | No IP management, least privilege | None significant |

## Troubleshooting
| Symptom | Fix |
|---|---|
| Web URL not loading | Wait about 5 min after apply; check `my_ip_cidr` matches your current IP |
| `502/504` from nginx | App tier still booting or waiting for DB; check `/api/health` |
| Pipeline fails at `init` | Remote backend (S3 + `tf-lock`) must exist; run `setup-cicd.sh` |
| Workflow region mismatch | The workflow sets `aws-region`; keep it equal to your `region` variable |
| No alert emails | Confirm the SNS subscription email |
| Unexpected charges | Run `terraform destroy`; check Billing and the Budget |

## Screenshots
Captured from a real deployment (setup to destroy). Click a group to expand.

<details>
<summary><b>1. Setup and CI/CD bootstrap</b> (5 screenshots)</summary>

**terraform init: providers installed (aws, random, archive)**

<img src="snap/Screenshot%202026-11-29%20214647.png" alt="terraform init: providers installed (aws, random, archive)" width="850">

**Project layout and setup-cicd.sh made executable**

<img src="snap/Screenshot%202026-11-29%20214736.png" alt="Project layout and setup-cicd.sh made executable" width="850">

**GitHub repo (aws-3tier-app) created by setup-cicd.sh**

<img src="snap/Screenshot%202026-11-29%20215002.png" alt="GitHub repo (aws-3tier-app) created by setup-cicd.sh" width="850">

**GitHub Actions: 3-tier app with CI/CD run succeeded (fmt, validate, plan, apply)**

<img src="snap/Screenshot%202026-11-29%20220009.png" alt="GitHub Actions: 3-tier app with CI/CD run succeeded (fmt, validate, plan, apply)" width="850">

**DynamoDB: tf-lock table for Terraform state locking**

<img src="snap/Screenshot%202026-11-29%20220626.png" alt="DynamoDB: tf-lock table for Terraform state locking" width="850">

</details>

<details>
<summary><b>2. Running application</b> (1 screenshots)</summary>

**Web UI: 3-Tier Notes app (nginx to Python API to MariaDB), notes saved and listed**

<img src="snap/Screenshot%202026-11-29%20220240.png" alt="Web UI: 3-Tier Notes app (nginx to Python API to MariaDB), notes saved and listed" width="850">

</details>

<details>
<summary><b>3. Compute and database</b> (3 screenshots)</summary>

**EC2: web and app instances running, 3/3 status checks passed**

<img src="snap/Screenshot%202026-11-29%20220810.png" alt="EC2: web and app instances running, 3/3 status checks passed" width="850">

**RDS: MariaDB db.t3.micro available**

<img src="snap/Screenshot%202026-11-29%20220659.png" alt="RDS: MariaDB db.t3.micro available" width="850">

**RDS: instance summary and connectivity**

<img src="snap/Screenshot%202026-11-29%20220713.png" alt="RDS: instance summary and connectivity" width="850">

</details>

<details>
<summary><b>4. Networking</b> (4 screenshots)</summary>

**VPCs**

<img src="snap/Screenshot%202026-11-29%20221044.png" alt="VPCs" width="850">

**VPC details**

<img src="snap/Screenshot%202026-11-29%20221119.png" alt="VPC details" width="850">

**VPC resource map: 2 AZs, public/private subnets, route tables, IGW, S3 gateway endpoint**

<img src="snap/Screenshot%202026-11-29%20221137.png" alt="VPC resource map: 2 AZs, public/private subnets, route tables, IGW, S3 gateway endpoint" width="850">

**Subnets: public and private per AZ**

<img src="snap/Screenshot%202026-11-29%20221225.png" alt="Subnets: public and private per AZ" width="850">

</details>

<details>
<summary><b>5. Monitoring and alerts</b> (9 screenshots)</summary>

**SNS subscription confirmation email**

<img src="snap/Screenshot%202026-11-29%20220448.png" alt="SNS subscription confirmation email" width="850">

**SNS confirmation email: Confirm subscription link**

<img src="snap/Screenshot%202026-11-29%20220510.png" alt="SNS confirmation email: Confirm subscription link" width="850">

**SNS confirmation page**

<img src="snap/Screenshot%202026-11-29%20220519.png" alt="SNS confirmation page" width="850">

**SNS: alerts topic**

<img src="snap/Screenshot%202026-11-29%20221730.png" alt="SNS: alerts topic" width="850">

**SNS: email subscription confirmed**

<img src="snap/Screenshot%202026-11-29%20221741.png" alt="SNS: email subscription confirmed" width="850">

**SNS: test message published**

<img src="snap/Screenshot%202026-11-29%20221806.png" alt="SNS: test message published" width="850">

**Test alert email received**

<img src="snap/Screenshot%202026-11-29%20221824.png" alt="Test alert email received" width="850">

**CloudWatch: web, app and DB CPU alarms and DB disk alarm, all OK**

<img src="snap/Screenshot%202026-11-29%20221709.png" alt="CloudWatch: web, app and DB CPU alarms and DB disk alarm, all OK" width="850">

**AWS Budget: $5 monthly budget, status Healthy**

<img src="snap/Screenshot%202026-11-29%20221939.png" alt="AWS Budget: $5 monthly budget, status Healthy" width="850">

</details>

<details>
<summary><b>6. Cleanup (terraform destroy)</b> (2 screenshots)</summary>

**terraform destroy: refreshing state**

<img src="snap/Screenshot%202026-11-29%20222049.png" alt="terraform destroy: refreshing state" width="850">

**Destroy complete: 44 resources destroyed**

<img src="snap/Screenshot%202026-11-29%20222421.png" alt="Destroy complete: 44 resources destroyed" width="850">

</details>

## Documentation
- [HLD](docs/HLD.md) | [LLD](docs/LLD.md) | [API](docs/API.md) | [OpenAPI](docs/openapi.yaml) | [Architecture diagrams](docs/architecture.md)
- [Design document (.docx)](docs/ThreeTier-Design-Document.docx)

## Roadmap
- ALB + Auto Scaling group
- HTTPS with ACM and a custom domain
- Secrets Manager for DB credentials
- Multi-AZ RDS
- CloudFront for the frontend
- CodeDeploy with health checks and rollback

## Cleanup
```bash
terraform destroy   # removes all 44 resources (RDS takes about 2 minutes)
```
