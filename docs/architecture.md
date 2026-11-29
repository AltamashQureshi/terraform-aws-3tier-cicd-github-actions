# Architecture & Flow Diagrams

(Mermaid: renders natively on GitHub, GitLab, and VS Code with a Mermaid extension.)

## 1. Architecture diagram

```mermaid
flowchart TB
  user([User - allowed IP only]) -->|HTTP 80| igw

  subgraph AWS["AWS Region"]
    subgraph VPC["VPC 10.0.0.0/16"]
      igw[Internet Gateway]
      subgraph PUB["Public subnets (2 AZ)"]
        web["WEB TIER<br/>EC2 nginx<br/>SG: 80 from my IP"]
      end
      subgraph PRIV["Private subnets (2 AZ, no NAT)"]
        app["APP TIER<br/>EC2 Python API :8080<br/>SG: 8080 from web SG"]
        db[("DATA TIER<br/>RDS MariaDB :3306<br/>SG: 3306 from app SG")]
      end
      s3e[S3 Gateway Endpoint - free]
    end
    s3[("S3 release bucket<br/>versioned, encrypted, private")]
    cw[CloudWatch alarms] --> sns[SNS email alerts]
    bud[AWS Budget $5] --> sns
  end

  igw --> web
  web -->|"/api proxy"| app
  app -->|SQL| db
  app -.->|pull releases + config| s3e -.-> s3
  web -.->|pull frontend release| s3
```

## 2. Deployment flow (pull-based CD)

```mermaid
flowchart LR
  dev[Developer edits app/ or frontend/] --> git[git push to main]
  git --> gha["GitHub Actions<br/>fmt - validate - plan - apply<br/>(OIDC role, no static keys)"]
  dev -.->|or run locally| tf
  gha --> tf[terraform apply]
  tf --> zip[archive_file builds zip]
  zip --> up[(S3 releases bucket<br/>app/release.zip<br/>web/release.zip<br/>config/app.env)]
  up --> timer["systemd timer on each EC2<br/>polls every 60s"]
  timer --> chk{ETag changed?}
  chk -- no --> timer
  chk -- yes --> swap["download - unzip - atomic swap"]
  swap --> restart["restart app service<br/>(web: nginx serves new files)"]
  restart --> live([New version live])
```

## 3. Request flow

```mermaid
sequenceDiagram
  actor U as User
  participant W as Web tier (nginx)
  participant A as App tier (Python API)
  participant D as RDS MariaDB
  U->>W: GET / (index.html)
  W-->>U: static frontend
  U->>W: POST /api/notes {text}
  W->>A: proxy to private IP :8080
  A->>D: INSERT INTO notes
  D-->>A: OK
  A-->>W: 201
  W-->>U: 201
  U->>W: GET /api/notes
  W->>A: proxy
  A->>D: SELECT latest 20
  D-->>A: rows
  A-->>U: JSON (via web tier)
```
