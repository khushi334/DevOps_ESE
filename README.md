# UC03 – Blue-Green CI/CD Pipeline: Black Friday Sale Storefront

A React + Node.js storefront that is released to AWS with **zero-downtime blue-green deployment**.
Every push to `main` is built, scanned and tested, deployed to the idle environment, and switched
live only after a person approves it. Rollback takes one click.

- **Live site (port 80):** http://uc03-bf-alb-1344002421.ap-south-1.elb.amazonaws.com
- **Test site, the idle colour (port 8080):** http://uc03-bf-alb-1344002421.ap-south-1.elb.amazonaws.com:8080
- **Pipeline runs:** [Actions tab](https://github.com/Shalu004/DevOps_ESE/actions)
- **Region:** AWS `ap-south-1` (Mumbai)

The links work only while the AWS environment is running. It is removed with `terraform destroy`
after the demo. Use `http://`: the load balancer has no HTTPS listener (see *Limitations*).

The page footer and `/api/version` show which colour (blue or green) and which version answered.

---

## How a release flows



```
 Developer                GitHub Actions (fresh Ubuntu runner per job)                 AWS (ap-south-1)
 ─────────                ─────────────────────────────────────────────                ────────────────
 git push ──► main ──►  1. Build, scan and test
                           gitleaks secret scan · npm audit · ESLint · 24 tests
                           package release (version = 1.2.0+<commit>)
                        2. Deploy to idle colour ───── OIDC login (no stored keys) ──► IAM role
                           pipeline/deploy-idle.sh ──── upload bundle ───────────────► S3
                                                   ──── create deployment ───────────► CodeDeploy ──► idle EC2
                                                   ──── smoke test :8080 ────────────► ALB test listener
                        3. Approval: "production" environment, required reviewer
                        4. Switch live traffic
                           pipeline/switch-traffic.sh ── swap listeners ─────────────► ALB :80 ⇄ :8080
                           health check, automatic swap back if unhealthy
 Rollback workflow (manual): swap the listeners back ───────────────────────────────► ALB
```

```
Internet ──► Application Load Balancer
               :80   LIVE ──► target group of the live colour ──► Auto Scaling group (1 × t3.micro)
               :8080 TEST ──► target group of the idle colour ──► Auto Scaling group (1 × t3.micro)
             Blue and green are identical, built from the same Terraform code (for_each).
             Switching = pointing the :80 listener at the other target group. It is instant: no DNS change.
```

## AWS services used

| Service | Role in the project |
|---|---|
| **VPC** (subnets, internet gateway, security groups) | Private network in 2 Availability Zones. Only the load balancer can reach the app port. There is no SSH. |
| **EC2 + Auto Scaling** | The blue and green servers (Amazon Linux 2023, t3.micro, one per colour) |
| **Elastic Load Balancing (ALB)** | Live listener :80 and test listener :8080, with health checks on `/health` |
| **CodeDeploy** | Installs a release on the idle colour's servers, runs the hooks in `appspec.yml`, rolls back automatically if they fail |
| **S3** | Encrypted, private bucket for release bundles and pipeline artifacts |
| **IAM** (roles and an OIDC provider) | Roles for EC2 and CodeDeploy, and a least-privilege role that only this repo's `main` branch can assume from GitHub Actions |
| **CloudWatch** | App and CodeDeploy agent logs, 4 alarms, dashboard `uc03-bf-blue-green` |
| **Systems Manager (SSM)** | Latest Amazon Linux image lookup, and server access without SSH |
| **CloudTrail** | Records who changed what, e.g. which pipeline run switched the listener |
| **CodePipeline, CodeBuild, CodeConnections** | An AWS-native version of the same pipeline, defined in `terraform/cicd.tf`. It is blocked by the account's CodeBuild quota of 0, so GitHub Actions runs the same scripts instead. |
| **CloudFront** *(optional, off)* | HTTPS in front of the ALB, in `terraform/cdn.tf`. It is off until AWS verifies the account for CloudFront. |

## Repository map: where to start reading

| Order | File | What you learn |
|---|---|---|
| 1 | [`.github/workflows/cicd.yml`](.github/workflows/cicd.yml) | The pipeline: its 3 jobs, the trigger and the approval |
| 2 | [`pipeline/deploy-idle.sh`](pipeline/deploy-idle.sh) | How the idle colour is found, deployed and smoke-tested |
| 3 | [`pipeline/switch-traffic.sh`](pipeline/switch-traffic.sh) | How the live switch, checks and auto-revert work |
| 4 | [`appspec.yml`](appspec.yml) and [`deploy/scripts/`](deploy/scripts/) | What CodeDeploy does on each server |
| 5 | [`terraform/load_balancer.tf`](terraform/load_balancer.tf) and [`compute.tf`](terraform/compute.tf) | The blue-green infrastructure itself |
| 6 | [`terraform/github_actions.tf`](terraform/github_actions.tf) and [`iam.tf`](terraform/iam.tf) | Who may do what (OIDC and IAM roles) |
| 7 | [`terraform/network.tf`](terraform/network.tf), [`security.tf`](terraform/security.tf), [`storage.tf`](terraform/storage.tf), [`monitoring.tf`](terraform/monitoring.tf) | Network, firewall rules, S3, CloudWatch |
| 8 | [`terraform/cicd.tf`](terraform/cicd.tf) and [`buildspec.yml`](buildspec.yml) | The AWS CodePipeline alternative |
| – | [`backend/`](backend/), [`frontend/`](frontend/) | The application (Express API and React UI) |
| – | [`local-demo/`](local-demo/) | Offline blue-green simulation with Docker (backup demo) |
| – | [`docs/DEMO-GUIDE.md`](docs/DEMO-GUIDE.md) | Presentation script, evidence and viva notes |

## Releasing a new version

```powershell
# make a change, e.g. text in frontend/src/App.jsx, then bump the version
cd backend; npm version 1.2.0 --no-git-tag-version; cd ..
git add -A
git commit -m "Release 1.2.0"
git push origin main
```
Then open the Actions tab and wait for the run to pause. Check the test URL, then click
**Review deployments → production → Approve and deploy**.
To undo a release: **Actions → Rollback → Run workflow**.

## Security

- **No credentials are stored** in the repo or in GitHub. GitHub Actions gets short-lived AWS access
  through OIDC. Locally, Terraform uses the AWS CLI profile `uc03-dev`. Every build runs a gitleaks
  secret scan.
- The GitHub role can only assume from `Shalu004/DevOps_ESE` (main branch or the production
  environment). It can only modify the two listeners, deploy to the two CodeDeploy groups, and
  write to `releases/` in the bucket.
- There is no SSH and no key pair. The app port accepts traffic only from the load balancer.
  IMDSv2 is required, disks are encrypted, and the app runs as a non-root user in a hardened
  systemd unit.

## Infrastructure commands

```powershell
cd terraform
terraform init
terraform plan  -out tfplan     # uses AWS profile uc03-dev; settings in terraform.tfvars
terraform apply tfplan
terraform destroy               # removes everything after the demo (≈ $1.83/day while running)
```
Copy `terraform/terraform.tfvars.example` to `terraform.tfvars` first. It is git-ignored and holds
no secrets.

## Limitations

- **HTTP only.** HTTPS through CloudFront is written but switched off, because AWS requires the
  account to be verified before CloudFront can be used.
- **The AWS CodePipeline version is blocked** by the account's CodeBuild concurrency quota of 0
  (an increase was requested). GitHub Actions runs the same steps.
- One instance per colour, to keep cost low. Products are in-memory sample data, and there is
  no database.
