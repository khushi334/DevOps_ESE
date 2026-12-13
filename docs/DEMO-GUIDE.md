# UC03 – Blue-Green CI/CD Pipeline: Demo and Viva Guide

Project: Black Friday Sale storefront (React + Node.js/Express) with a blue-green release process.
Repository: `Shalu004/DevOps_ESE` (branch `main`).

> **The honest one-line status (say this early):**
> The AWS pipeline is fully written as code (Terraform, CodeBuild, CodeDeploy, CodePipeline), but it
> has **not been deployed**: our AWS account belongs to an AWS Organization whose service control
> policy blocks the EC2 and SSM calls Terraform needs. So today we demonstrate the **same blue-green
> process locally with Docker**, using the same application package, build checks and health checks.

---

## 0. Before you present (5 minutes before)

1. Start **Docker Desktop** and wait until it says *Engine running*.
2. Open **VS Code → Terminal → New Terminal** (PowerShell) and go to the project folder.
   Every command in this guide must be run from this folder, **not** from `backend\`:
   ```powershell
   cd C:\Users\musha\OneDrive\Desktop\ese_DEVOPS
   ```
3. Check the demo is running and healthy:
   ```powershell
   node local-demo/bluegreen.mjs status
   ```
   Expected (the state on 13 Dec 2026, 22:27 IST):
   ```
     LIVE http://localhost:8000  ->  BLUE   1.1.0  healthy
     TEST http://localhost:8001  ->  GREEN  1.1.0  healthy
   ```
   If the versions differ because you rehearsed, that is fine. Read the colours and versions
   from this output and use them in place of the ones in this guide.
   If it says *"The demo is not running"*, use the reset in [section 8](#8-optional-reset-to-a-clean-starting-point).
4. Open two browser tabs: <http://localhost:8000> (LIVE) and <http://localhost:8001> (TEST).
   The **footer** of each page shows the colour and version, e.g. `BLUE · V1.1.0`.

**Rules while presenting**

- Never add `--yes` during the presentation. Then nothing can go live unless you type `yes` yourself.
- Do **not** press Ctrl+C while a release is validating (the ~30-second health-check wait).
- `rollback` is a **toggle**: it swaps LIVE and TEST. Run it **once**.
- Run each `release` command **once**. Running the same release twice deploys it to both colours.

---

## 1. Presentation flow (about 6 minutes)

| Time | What you show | What you say |
|---|---|---|
| 0:00–0:45 | Title, problem | A sale site cannot go down during a release. Blue-green keeps two identical environments: one serves customers (LIVE), the other receives the new release (IDLE). We test the idle one, then switch traffic in one step, and can switch back instantly. |
| 0:45–1:45 | Architecture ([section 6](#6-viva-points)) | The AWS design: GitHub → CodePipeline → CodeBuild → CodeDeploy to the idle Auto Scaling group → manual approval → swap the load balancer listeners. Give the honest status statement from the top of this guide. |
| 1:45–2:15 | Current state ([section 2](#2-show-the-current-environments-live-blue-test-green)) | LIVE is BLUE, TEST is GREEN. Point at the two footers. |
| 2:15–4:00 | Successful release + approval ([section 3](#3-successful-release-with-manual-approval)) | The stages run: secret scan / audit / lint / 24 tests, package, deploy to idle, validate. At the approval prompt, show LIVE is still the old version while TEST has the new one. Type `yes`. |
| 4:00–4:30 | Rollback ([section 3.4](#34-optional-instant-rollback-30-seconds)) | One command switches back. Nothing is rebuilt or redeployed. |
| 4:30–5:30 | Failed deployment ([section 4](#4-failed-deployment-and-automatic-recovery)) | A deliberately broken release fails its health check. It is removed automatically and the previous idle release is restored. Customers on LIVE never see it. |
| 5:30–6:30 | Proven vs not yet on AWS ([section 5](#5-what-the-local-simulation-proves--and-what-it-does-not)), security, cost, cleanup | Be explicit about what was and was not tested. |
| 6:30–7:00 | Questions | |

---

## 2. Show the current environments (LIVE BLUE, TEST GREEN)

```powershell
# The containers: router (load balancer), blue, green
docker ps --filter name=bf-

# Which colour is LIVE and which is TEST, with version and health
node local-demo/bluegreen.mjs status

# Ask each environment who it is
Invoke-RestMethod http://localhost:8000/api/version
Invoke-RestMethod http://localhost:8001/api/version

# The health endpoint the checks use
Invoke-RestMethod http://localhost:8000/health

# The router tells you which environment answered
(Invoke-WebRequest http://localhost:8000/ -UseBasicParsing).Headers['X-Environment']

# Open both in the browser, then scroll to the footer
Start-Process http://localhost:8000
Start-Process http://localhost:8001
```

What to point out:
- `bf-router` publishes the ports: 8000 → LIVE and 8001 → TEST. It plays the AWS Application
  Load Balancer's role (listener :80 = live, :8080 = test).
- `/api/version` on 8000 says `color : blue`; on 8001 it says `color : green`.
- The `X-Environment` header is `blue` on port 8000.

---

## 3. Successful release with manual approval

### 3.1 Start the release

```powershell
node local-demo/bluegreen.mjs release --version 1.2.0
```

It takes about 45–60 seconds. If time is short, add `--skip-checks` to skip stage 2.
Say that you skipped it.

### 3.2 What appears, stage by stage

```
=== Stage 1: Source ===
  Commit <latest commit> on main
```
If there are uncommitted changes, an extra line says
`Note: there are uncommitted changes; they are included in this local build`. It is harmless.

```
=== Stage 2: Build checks (secret scan, audit, lint, tests) ===
  gitleaks is not installed locally: secret scan skipped here (it runs in CodeBuild)
  $ npm audit --audit-level=high   (in backend)
found 0 vulnerabilities
  ...  eslint ...
ℹ tests 24
ℹ pass 24
ℹ fail 0
```
These checks mirror `buildspec.yml`, the AWS build. If `npm audit` fails because a new advisory
was published, say so: *the build check is doing its job*. Then re-run with `--skip-checks`.

```
=== Stage 3: Package and build image ===
  $ node scripts/package.mjs --strict
  ...
  OK  image bf-app:1.2.0 built
```

```
=== Stage 4: Deploy to the IDLE environment and validate ===
  LIVE is BLUE; deploying 1.2.0 to the IDLE environment GREEN
  Stopped previous idle release 1.1.0
  Started bf-green; validating through the TEST port http://localhost:8001
  OK  /health returns 200
  OK  /api/version reports 1.2.0 on green
  OK  /api/products returns 8 products
  OK  storefront page is served
  OK  1.2.0 is healthy on GREEN (not live yet). Test it at http://localhost:8001
```
These are the same four checks as `deploy/scripts/validate_service.sh`, the CodeDeploy
*ValidateService* hook.

### 3.3 The manual approval prompt

```
=== Stage 5: Manual approval ===
  Open http://localhost:8001 and check the new release (footer shows the colour and version).
  Approve switching LIVE traffic to GREEN? Type "yes" to approve:
```

**Leave the prompt waiting**, then show:
- <http://localhost:8000> footer: still `BLUE · V1.1.0`. Customers are unaffected.
- <http://localhost:8001> footer: `GREEN · V1.2.0`. The new release is ready for testing.

Type `yes` and press Enter:
```
=== Stage 6: Switch traffic ===
  SWITCH: LIVE BLUE -> GREEN (1.2.0)
  Pre-switch check of the target through the TEST port:
  OK  ... (4 checks)
  Router updated; verifying the LIVE port:
  OK  ... (4 checks)
  OK  LIVE traffic is now on GREEN 1.2.0 at http://localhost:8000
  BLUE is now idle and kept for instant rollback (TEST port http://localhost:8001)
```
Refresh <http://localhost:8000>. The footer is now `GREEN · V1.2.0`.

If you type anything other than `yes`:
```
  Not approved. The release stays on the idle GREEN environment; LIVE is unchanged.
  Approve later with: node local-demo/bluegreen.mjs approve
```

Then run `node local-demo/bluegreen.mjs status`:
```
  LIVE http://localhost:8000  ->  GREEN  1.2.0  healthy
  TEST http://localhost:8001  ->  BLUE   1.1.0  healthy
```

### 3.4 Optional: instant rollback (30 seconds)

```powershell
node local-demo/bluegreen.mjs rollback
```
```
  ROLLBACK: LIVE GREEN -> BLUE (1.1.0)
  Pre-switch check of the target through the TEST port:
  ...
  OK  LIVE traffic is now on BLUE 1.1.0 at http://localhost:8000
  GREEN is now idle and kept for instant rollback (TEST port http://localhost:8001)
```
The `ROLLBACK: LIVE X -> Y` line is printed *before* the checks, so it is the plan. The
`OK LIVE traffic is now on …` line is the result.

Rollback is a swap. Running it a second time switches back again. It refuses to switch to an
environment that is empty or unhealthy.

---

## 4. Failed deployment and automatic recovery

This simulates a release that is broken in production. It sets `FORCE_UNHEALTHY=true`, which makes
only `/health` return **503** (`backend/src/app.js`). The version, product and storefront checks are
never reached, because validation stops at the first failure.

### 4.1 Before: record the LIVE state

```powershell
node local-demo/bluegreen.mjs status
Invoke-RestMethod http://localhost:8000/api/version
docker exec bf-router head -1 /etc/nginx/conf.d/default.conf
```
The last command prints the router's record of which colour is live, e.g. `LIVE=blue IDLE=green`.

### 4.2 Optional: watch live traffic in a second terminal

Open a second terminal (**Terminal → New Terminal**) and run:
```powershell
while ($true) { try { $r = Invoke-RestMethod http://localhost:8000/api/version -TimeoutSec 3; "{0:HH:mm:ss} OK {1} {2}" -f (Get-Date), $r.color, $r.version } catch { "{0:HH:mm:ss} FAILED {1}" -f (Get-Date), $_.Exception.Message }; Start-Sleep -Milliseconds 500 }
```
Stop it later with Ctrl+C. It should print only `OK` lines with the same colour throughout.

### 4.3 Run the broken release (no `--yes`)

```powershell
node local-demo/bluegreen.mjs release --version 1.3.0-broken --unhealthy --skip-checks
$LASTEXITCODE
```
Check the spelling of `--unhealthy`. A misspelled flag is ignored, and the release would be a
healthy one. Without `--yes`, it would then stop at the approval prompt, where you type `no`.

Expected output, if you did the rollback in 3.4 (idle = GREEN with 1.2.0):
```
=== Stage 4: Deploy to the IDLE environment and validate ===
  LIVE is BLUE; deploying 1.3.0-broken to the IDLE environment GREEN
  FORCE_UNHEALTHY=true: this release is expected to FAIL validation
  Stopped previous idle release 1.2.0
  Started bf-green; validating through the TEST port http://localhost:8001
  FAIL /health did not return 200 (last result: HTTP 503)
  Last application log lines:
    {"time":"...","level":"info","message":"request",...,"path":"/health","status":503,...}
  Automatic rollback: previous idle release 1.2.0 restored on GREEN

ERROR: Deployment FAILED. Traffic was never switched: LIVE is still BLUE.
```
`$LASTEXITCODE` prints `1`. The wait before `FAIL` is about 30 seconds (30 health-check attempts).

If you skipped the rollback, the colours are reversed: LIVE is GREEN, the broken release goes
to BLUE, and BLUE 1.1.0 is restored.

### 4.4 After: prove LIVE did not change

```powershell
node local-demo/bluegreen.mjs status
Invoke-RestMethod http://localhost:8000/health
docker exec bf-router head -1 /etc/nginx/conf.d/default.conf
docker ps --filter name=bf-
```
Check each of these:
- LIVE has the same colour and version as in 4.1, and is `healthy`. `/health` shows `status : ok`.
- The `LIVE=` record in the router is unchanged.
- TEST is healthy again with its previous version.
- There is no `bf-...-previous` container left.
- The second terminal shows only `OK` lines.

**What this maps to on AWS:** CodeDeploy's *ValidateService* hook fails, and the deployment group's
automatic rollback (`auto_rollback_configuration`, event `DEPLOYMENT_FAILURE`) redeploys the last good
revision. The pipeline stops before *Approval*, so the listeners are never swapped. This is the
design only. It has not been run on AWS.

---

## 5. What the local simulation proves – and what it does not

### 5.1 Verified locally (with evidence)

| Claim | Evidence |
|---|---|
| Backend tests pass | `backend/reports/junit.xml` (written 13 Dec 2026, 22:04 IST): 24 test cases, 0 failures. The same 24/24 appeared in the terminal output of the release run. |
| Dependency audit is clean (high and above) | `npm audit --audit-level=high` printed `found 0 vulnerabilities` for backend and frontend in the same run |
| Deployment package builds in strict mode | `node scripts/package.mjs --strict` succeeded, writing `version.json` with the commit |
| New release goes to the IDLE side only, is validated, and waits for approval | Release output (section 3); container history in `docker events` |
| Traffic switch and rollback, with checks before and after | Router reload log (`docker logs bf-router`, `SIGHUP` lines) and app request logs show the pre-check → switch → post-check order |
| Broken release never reaches LIVE and the idle side is restored | `docker events`, 13 Dec 2026, 22:26:21–22:26:54 IST: `bf-green 1.2.0-broken` was created, failed, was destroyed after about 31 s, and `bf-green 1.1.0` was renamed back and started. There was **no router reload** in that window, and `bf-blue` (LIVE) was not restarted. |
| Switching causes no failed requests locally | Development test on 13 Dec 2026, with a script requesting the LIVE port every 20 ms: 0 failures out of 532 requests during a switch, and 0 out of 75 during a rollback. During a failed release, all 1,460 LIVE requests were answered by the live colour. Re-run with section 4.2 to show this live. |
| EC2 setup script and deployment hook scripts work on Amazon Linux 2023 | Tested in an Amazon Linux 2023 Docker container (with systemd) during development. Node 22 installed, CodeDeploy agent installed and running, app service started and validated. The CloudWatch agent could not start there, because a container has no EC2 metadata service. **This was not a real EC2 instance.** |
| AWS traffic-switch scripts' logic | `pipeline/switch-traffic.sh` and `deploy-idle.sh` were run against a *fake* AWS CLI in 30 scenarios during development, and all passed. This tests the script logic only, not AWS. |
| Terraform is syntactically valid | `terraform fmt -check` and `terraform validate` passed |
| No secrets in the repository | gitleaks scan of the full Git history and the working folder: no leaks. The built frontend contains no keys. |

### 5.2 NOT deployed or tested on AWS

| Item | Status |
|---|---|
| Any AWS resource for this project | **None exist.** No Terraform state was ever created. |
| `terraform plan` | **Failed** in `ap-south-1` and in `us-east-1`. The errors were `ec2:DescribeAvailabilityZones` and `ssm:GetParameter` … *"with an explicit deny in a service control policy"* (organization policy `p-2ykickjd`). A complete plan was never produced. |
| `terraform apply` / `destroy` | Never run |
| CodePipeline, CodeBuild, CodeDeploy, console approval, GitHub connection | Never run in AWS |
| ALB listener swap and AWS rollback project | Never run in AWS |
| CloudWatch logs, alarms, dashboard, SNS email | Never created |
| IAM roles, and the proposed least-privilege policies in `docs/iam/` | Never created or attached |
| Real cost | Only an estimate from public prices (section 6.6). No bill exists. |

### 5.3 Differences between the local demo and the AWS design

| AWS design | Local demo |
|---|---|
| Application Load Balancer, listeners :80 / :8080 | nginx container, host ports 8000 / 8001 |
| Two Auto Scaling groups of EC2 instances in 2 Availability Zones | Two containers on one laptop (no high availability) |
| CodePipeline + CodeBuild + CodeDeploy | One Node.js script, `local-demo/bluegreen.mjs` |
| Approval in the AWS console, with a link to the test URL | Typing `yes` in the terminal |
| ALB health checks (`/health`, every 10 s, 2 failures = unhealthy) | Script health checks (`/health`, 30 attempts ~1 s apart) |
| Release bundle stored in S3; systemd service on EC2 | Docker image `bf-app:<version>` |
| gitleaks always runs in CodeBuild | gitleaks is skipped locally, because it is not installed |
| CloudWatch logs, alarms and dashboard | Container logs (`docker logs bf-green`) |

---

## 6. Viva points

### 6.1 Architecture (AWS design, defined in `terraform/`)

```
GitHub (main) --CodeConnections--> CodePipeline V2 (execution mode QUEUED)
  1 Source        GitHub source action (change detection on)
  2 Build         CodeBuild: gitleaks 8.30.1 (checksum-verified), npm audit, ESLint,
                  24 tests (JUnit report), package -> artifact
  3 DeployToIdle  CodeBuild runs pipeline/deploy-idle.sh: find idle colour from the
                  ALB, upload bundle to S3, CodeDeploy in-place to the IDLE group,
                  wait for healthy targets, smoke-test through :8080
  4 Approval      Manual approval; message shows version, idle colour, test URL
  5 SwitchTraffic CodeBuild runs pipeline/switch-traffic.sh: check target healthy
                  + correct version, swap listeners, verify, auto-revert on failure
  (+ separate CodeBuild "rollback" project: the same swap, run on demand)

Internet --> ALB :80   (LIVE) --> target group of the live colour --> ASG blue  (1 x t3.micro, AL2023)
             ALB :8080 (TEST) --> target group of the idle colour --> ASG green (1 x t3.micro, AL2023)
```

- **Network:** VPC `10.20.0.0/16`, 2 public subnets in 2 Availability Zones, internet gateway,
  **no NAT gateway** (a cost decision).
- **Compute:** Amazon Linux 2023 (latest image looked up from SSM), t3.micro, 1 instance per
  colour, launch templates, Auto Scaling groups.
- **Target groups:** health check `/health`, expects 200, interval 10 s, healthy/unhealthy
  threshold 2/2, deregistration delay 30 s.
- **Why `ignore_changes = [default_action]` on the listeners:** the pipeline swaps the listeners
  at run time. Without this, the next `terraform apply` would undo the swap.
- **CodeDeploy:** in-place deployment `WITHOUT_TRAFFIC_CONTROL` to the idle colour's deployment
  group (traffic is controlled by the listener swap instead), auto-rollback on `DEPLOYMENT_FAILURE`.
  Lifecycle hooks are in `appspec.yml`: ApplicationStop → BeforeInstall → AfterInstall →
  ApplicationStart → ValidateService.

### 6.2 AWS services used and why

| Service | Purpose |
|---|---|
| CodePipeline (V2) | Orchestrates the release stages, including manual approval |
| CodeConnections (CodeStar connection) | GitHub access without storing a token |
| CodeBuild (4 projects) | Build/test/scan, deploy-to-idle, switch traffic, rollback |
| CodeDeploy | Installs the release on the idle Auto Scaling group and validates it |
| EC2 + Auto Scaling | Blue and green environments |
| Application Load Balancer | LIVE (:80) and TEST (:8080) listeners. Switching = swapping target groups. |
| S3 | Pipeline artifacts and release bundles |
| IAM | 6 roles: EC2, CodeDeploy, CodePipeline, 3 × CodeBuild (build, deploy, switch; rollback reuses switch) |
| CloudWatch | Logs, alarms, dashboard |
| SNS (optional) | Alarm email, only if `alarm_email` is set |
| Systems Manager | Latest AMI lookup. The instance role allows SSM access without SSH. |

### 6.3 Security

- **No credentials in code.** Terraform uses the local AWS CLI profile (`aws_profile = "uc03-dev"`).
  AWS services use IAM roles, and GitHub uses CodeConnections. `.gitignore` excludes `.env`, keys,
  `*.tfvars`, `*.tfstate` and `.npmrc`. gitleaks found no secrets in the Git history.
- **Network:** no SSH. There is no port 22 rule and no key pair. The app port 3001 accepts traffic
  only from the ALB security group. Instances may send outbound traffic only on HTTPS (443).
- **Instances:** IMDSv2 required, encrypted gp3 root volumes (8 GB), app runs as the non-root
  user `bfapp` under a hardened systemd unit (`NoNewPrivileges`, empty capability set,
  `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, …).
- **S3 bucket:** public access blocked, AES-256 encryption, versioning, TLS-only bucket
  policy (`aws:SecureTransport`), lifecycle expiry of 14 and 30 days.
- **Pipeline:** secret scan, dependency audit, lint and tests must pass before anything is
  deployed. The traffic switch refuses an unhealthy target or a version mismatch.
- **Application:** security headers including a Content-Security-Policy and `nosniff`, no
  `x-powered-by`, server-side price calculation (client prices are ignored), input validation,
  body size limit.
- **Local demo:** containers run as user `node`, read-only filesystem, all capabilities dropped,
  `no-new-privileges`.
- **Be honest:** the IAM user currently has broad permissions (PowerUser + IAMFullAccess).
  Least-privilege policies were drafted in `docs/iam/` but **not applied**. A known gap remains
  (role creation needs a permissions boundary). The site is HTTP only, with no HTTPS certificate.
  The test listener (:8080) is open to `0.0.0.0/0` by default. It can be restricted with
  `test_listener_cidrs`.

### 6.4 Monitoring (designed; not created on AWS)

- Structured JSON request logs from the app, shipped by the CloudWatch agent to
  `/uc03-bf/app` (streams `<colour>/<instance-id>`). CodeDeploy agent logs and CodeBuild logs
  also go to CloudWatch. That is 5 log groups, each with 7-day retention.
- 4 alarms:
  - `uc03-bf-blue-unhealthy-hosts` and `uc03-bf-green-unhealthy-hosts`
  - `uc03-bf-app-5xx-errors` (more than 5 target 5xx errors)
  - `uc03-bf-alb-5xx-errors` (more than 5 load balancer 5xx errors)
- Dashboard `uc03-bf-blue-green` with 4 widgets:
  - requests per environment (shows the switch)
  - healthy instances per environment
  - 5xx errors
  - recent app requests
- `/health` and `/api/version` show which colour and version is serving.

### 6.5 Terraform

- Files: `versions.tf`, `providers.tf`, `variables.tf`, `main.tf`, `network.tf`, `security.tf`,
  `load_balancer.tf`, `compute.tf`, `iam.tf`, `storage.tf`, `cicd.tf`, `monitoring.tf`, `outputs.tf`,
  `templates/user_data.sh.tftpl`.
- 54 `resource` blocks. Blue and green are created from the same code with `for_each` over
  `["blue", "green"]`, so the two environments cannot drift apart.
- Terraform 1.14.7, AWS provider `>= 6.70, < 7.0` (lock file committed), `default_tags`
  `Project=UC03-BlueGreen`. State is local and git-ignored.
- Outputs: `live_url`, `test_url`, `github_connection_arn`, `github_connection_status`,
  `pipeline_name`, `artifacts_bucket`, `app_log_group`, `dashboard_name`, `rollback_command`.
- Validation: `fmt -check` and `validate` pass. `plan` blocked by the organization policy
  (section 5.2).

### 6.6 Cost (estimate only; nothing has been billed)

On-demand prices for `ap-south-1` (Mumbai) from the AWS public price list, collected during
development. Taxes and free-tier credits are excluded.

| Item | Rate | Per hour |
|---|---|---|
| Application Load Balancer | $0.0239/h + ~1 LCU × $0.008 | ≈ $0.032 |
| 2 × t3.micro | $0.0112/h each | $0.0224 |
| 4 public IPv4 addresses (2 ALB + 2 instances) | $0.005/h each | $0.020 |
| 2 × 8 GB gp3 | $0.0912 per GB-month | ≈ $0.002 |
| **Total while running** | | **≈ $0.076/h ≈ $1.83/day ≈ $56/month** |

Usage-based extras, small for a demo:
- CodeBuild small instance: $0.00003 per second
- CodePipeline V2: $0.002 per action-minute, with the first 100 minutes per month free
- CloudWatch Logs: $0.67 per GB ingested
- Alarms: $0.10 per alarm per month (4 alarms)

Cost decisions: no NAT gateway (≈ $0.056/h saved), t3.micro, 1 instance per colour, 7-day log
retention, S3 lifecycle expiry.

### 6.7 Cleanup

- **AWS (if it is ever deployed):** `terraform destroy` removes everything. The artifact bucket
  has `force_destroy = true`, so it is emptied automatically.
- **Local demo:**
  ```powershell
  node local-demo/bluegreen.mjs down            # removes bf-blue, bf-green, bf-router and the network
  node local-demo/bluegreen.mjs down --images   # also deletes the bf-app images
  ```
  Run `down` **after** the presentation, not before. It removes the running demo.

---

## 7. Known limitations and honest statements

**Say:**
- "The AWS infrastructure and pipeline are written and validated as code, but not deployed.
  `terraform plan` was blocked by our AWS Organization's service control policy."
- "The blue-green process (deploy to idle, validate, approve, switch, rollback, failed-release
  recovery) is demonstrated locally with Docker, using the same application package and checks."
- "The deployment scripts were tested in an Amazon Linux 2023 container, not on a real EC2 instance."
- "The AWS switch scripts were tested against a simulated AWS CLI, not real AWS."
- "The cost figures are estimates from public prices."

**Do not say:**
- "The pipeline runs on AWS", "we deployed to EC2", or "CodeDeploy rolled back".
- "The ALB switch works", "the alarms fire", or "the dashboard shows …". These were never run.
- "Zero downtime is guaranteed". Locally, we observed 0 failed requests in our tests. That is not
  a guarantee, and it was not measured on AWS.
- "It is highly available". The local demo runs on one laptop. The AWS design has 1 instance
  per colour.

**Known limitations:**
- AWS deployment is blocked by the organization policy. It needs the account owner to allow
  EC2/SSM, or a different AWS account.
- HTTP only (no HTTPS certificate). 1 instance per colour.
- The IAM user has broad permissions. The least-privilege policies are drafted but not applied.
- Local demo:
  - no lock against two commands running at once
  - unknown flags are ignored
  - `rollback` is a toggle, not "return to the last good version"
  - Ctrl+C during validation skips the automatic recovery, and the next release then deletes
    the saved previous version
  - if the router container is recreated, routing resets to BLUE
  - gitleaks is skipped when it is not installed
- The database layer is out of scope. Products are in-memory sample data and orders are not stored.

---

## 8. Optional: reset to a clean starting point

Only if the demo is broken or missing. **This deletes and recreates the demo containers.**
```powershell
node local-demo/bluegreen.mjs down
node local-demo/bluegreen.mjs release --version 1.0.0 --skip-checks    # type yes -> GREEN 1.0.0 live
node local-demo/bluegreen.mjs release --version 1.1.0 --skip-checks    # type yes -> BLUE 1.1.0 live
node local-demo/bluegreen.mjs status   # LIVE BLUE 1.1.0, TEST GREEN 1.0.0
```
After the first release, <http://localhost:8001> shows *"BLUE environment: no release running"*
(HTTP 502). That is expected: BLUE is empty until the second release.

If you rehearse the flow more than once, use new version numbers each time (e.g. `1.2.1`,
`1.3.1-broken`), so the footers visibly change.

---

## 9. Likely viva questions

- **Why blue-green instead of updating servers in place?** Customers never hit a half-updated
  server. The new version is tested on the idle side first, and rollback is a traffic switch
  (seconds), not a redeploy.
- **What happens if the new version is broken?** It fails validation on the idle side. CodeDeploy
  rolls the idle side back, the pipeline stops before approval, and LIVE is untouched (section 4).
- **What if the problem appears only after switching?** `switch-traffic.sh` re-checks the live
  listener and swaps back automatically if that fails. Later, the rollback project switches back
  on demand.
- **Why manual approval?** A human checks the release on the test URL before customers see it.
- **Why does Terraform ignore listener changes?** Because the pipeline owns which colour is
  live. Otherwise Terraform would undo the switch on the next apply.
- **How are secrets handled?** None are stored. The AWS CLI profile is used locally, services
  use IAM roles, GitHub uses CodeConnections, and gitleaks scans every build.
- **Why didn't you deploy to AWS?** The organization's service control policy explicitly denies
  `ec2:DescribeAvailabilityZones` and `ssm:GetParameter`, so `terraform plan` fails before
  creating anything. Our IAM permissions cannot override that.
