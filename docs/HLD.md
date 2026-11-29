# High-Level Design (HLD): 3-Tier Application

## 1. Purpose
Demonstrate a classic web / app / data architecture on AWS with network isolation, tier-to-tier security, and built-in automated deployment, using only Free Tier resources.

## 2. Scope
In scope: VPC, web tier (nginx EC2), app tier (Python EC2, private), data tier (RDS MariaDB), S3-based release delivery, CI/CD workflow, monitoring, budget.
Out of scope: ALB/Auto Scaling, HTTPS/custom domain, Multi-AZ database, NAT, WAF, user authentication.

## 3. Architecture Overview
![Architecture](diagrams/architecture.svg)

| Tier | Component | Subnet | Exposure |
|---|---|---|---|
| Web | EC2 + nginx (static frontend + reverse proxy) | Public | HTTP 80 from allowed IP only |
| App | EC2 + Python HTTP API :8080 | Private | Only from web security group |
| Data | RDS MariaDB 10.11, db.t3.micro, 20 GB | Private | Only from app security group |
| Delivery | S3 release bucket | n/a | IAM-restricted, private |

Request path: User -> Internet Gateway -> nginx -> (`/api`) Python API -> MariaDB.

## 4. Deployment Architecture
![Deployment flow](diagrams/deployment-flow.svg)

Pull-based continuous delivery: Terraform packages `app/` and `frontend/` into zips and uploads them to S3. A systemd timer on each instance polls the object's ETag every 60 s; on change it downloads, swaps atomically and restarts. No inbound access, SSH or SSM is needed for the app tier.

## 5. Key Design Decisions
| Decision | Rationale | Trade-off |
|---|---|---|
| nginx EC2 instead of ALB | ALB is not reliably free | Single entry point, no auto scaling |
| No NAT gateway | Saves about $32/month | App tier uses S3 gateway endpoint; dependencies are vendored |
| Pull-based deploy via S3 | Works for private instances with no NAT/SSM | Up to 60 s rollout delay; no health-gated rollback |
| MariaDB (not PostgreSQL) | `pymysql` is pure Python and works with native password auth | Fewer engine features |
| Config in private S3 object | Free, reachable via gateway endpoint | Secret is in S3 and Terraform state; production should use Secrets Manager |
| SG chaining (SG-to-SG rules) | No IP management, least privilege | None significant |

## 6. Non-Functional Requirements
- **Security:** private app/data tiers, SG chaining, encrypted RDS/EBS/S3, IMDSv2, per-tier least-privilege IAM, no public DB, no SSH.
- **Availability:** subnets in 2 AZs but single instances and single-AZ RDS (free-tier limit); RPO/RTO are best-effort (1-day automated backup).
- **Scalability:** vertical only in this version; designed so an ALB + ASG can replace the web/app instances.
- **Cost:** $0 within free tier for about 15 days of two instances (shared 750 hrs); $5 budget alert.
- **Observability:** CloudWatch alarms (web/app/db CPU, DB free storage) -> SNS email; `/api/health` verifies DB connectivity.

## 7. Assumptions and Risks
- Free-tier eligibility; region supports `t3.micro` and `db.t3.micro`.
- Risk: two EC2 instances running all month exceed 750 hours. Mitigation: destroy after demos.
- Risk: DB password stored in S3 object. Mitigation: encrypted private bucket; move to Secrets Manager later.

## 8. Future Enhancements
ALB + Auto Scaling, ACM/HTTPS, Secrets Manager, Multi-AZ RDS, CloudFront for the frontend, CodeDeploy with health checks and rollback.
