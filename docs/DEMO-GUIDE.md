# UC03 – Blue-Green CI/CD Pipeline: Demo and Viva Guide

Project: Black Friday Sale storefront (React + Node.js/Express), released with blue-green deployment.
Repository: `Shalu004/DevOps_ESE` (branch `main`). AWS region: `ap-south-1` (Mumbai).

> **One-line status (say this early):**
> The project runs on AWS. Every push to `main` is built, scanned and tested by GitHub Actions,
> deployed by AWS CodeDeploy to the idle colour, and switched live by the load balancer after a
> manual approval. The infrastructure is Terraform. HTTPS and the AWS CodePipeline version are
> written but switched off, because of two AWS account limits (section 5).

| | URL |
|---|---|
| LIVE (port 80) | http://uc03-bf-alb-1344002421.ap-south-1.elb.amazonaws.com |
| TEST, the idle colour (port 8080) | http://uc03-bf-alb-1344002421.ap-south-1.elb.amazonaws.com:8080 |
| Pipeline | https://github.com/Shalu004/DevOps_ESE/actions |

The footer of each page shows the colour and version, e.g. `BLUE · V1.1.0`.
Always type `http://`. The site has no HTTPS, and some browsers try `https://` automatically.

---

## 0. Before you present (5 minutes before)

1. Open 4 things:
   1. Tab 1: the **LIVE** URL
   2. Tab 2: the **TEST** URL
   3. Tab 3: the **Actions** page, logged in to GitHub as Shalu004
   4. **VS Code** with a terminal (PowerShell) in `C:\Users\musha\OneDrive\Desktop\ese_DEVOPS`
2. Scroll tabs 1 and 2 to the footer. Note which colour and version each shows. The colours swap
   after every release, so always read the current state rather than assuming it.
3. Run `git pull` so your local copy matches GitHub.
4. Decide the next version number. It is one higher than the live version (for example, if live
   is 1.2.0, use 1.3.0). Also decide a word to change on the page.

---

## 1. Presentation script (about 8 minutes)

### Step 1: Show the live site (1 min)
**Do:** show tab 1 and scroll to the footer.
**Say:** *"This is our Black Friday store on AWS. There are two identical servers, blue and green,
behind a load balancer. One serves customers on port 80. The other is idle, and we use it to test
the next release on port 8080."*

### Step 2: Make a change and push it (1 min)
**Do:** open `frontend/src/App.jsx`. Find the line with the text `className="hero-note"` (around
line 210) and change the words inside it, e.g. `Mega deals!`. Save. Then run:
```powershell
cd backend; npm version 1.3.0 --no-git-tag-version; cd ..
git add -A
git commit -m "Release 1.3.0: new sale text"
git push origin main
```
**Say:** *"I changed the page and the version, and pushed to GitHub. That is all a developer does.
From here, everything is automatic."*

### Step 3: Watch the pipeline (about 3–4 min)
**Do:** on tab 3, click the new run (it has your commit message).
**Say while it runs:**
- *"Job 1 is CI. It runs a gitleaks secret scan, `npm audit`, ESLint and 24 automated tests. If any
  check fails, the run stops here and customers are never affected."*
- *"Job 2 is CD. GitHub logs in to AWS with a short-lived OIDC token, with no stored keys. The
  bundle goes to S3, and CodeDeploy installs it only on the idle colour, then it is smoke-tested."*
- *"Now it has stopped at the approval gate. Nothing reaches customers without a human approving."*

### Step 4: Test before going live (1 min)
**Do:** refresh tab 2 (TEST). It shows your new text and the new version. Refresh tab 1 (LIVE). It
still shows the old version.
**Say:** *"The new version runs on the idle colour and can be tested, while customers still see the
old one. That is the core idea of blue-green."*

### Step 5: Approve, and live switches instantly (1 min)
**Do:** on tab 3, click **Review deployments**, tick **production**, then click **Approve and
deploy**. When the last job turns green (about 30 s), refresh tab 1.
**Say:** *"After approval, the load balancer's live listener was pointed at the new colour. It is
instant, with no DNS change and no downtime. The old version stays on the other colour, ready for
rollback."*

### Step 6 (optional): Rollback (1 min)
**Do:** on tab 3, click **Rollback** in the left menu, then **Run workflow**, then **Run
workflow**. After about 30 s, refresh tab 1. The previous version is live again.
**Say:** *"If a release has a problem, one click puts the previous version back. Nothing is rebuilt."*

### Optional: show the AWS side
These can be opened in the AWS console (region **Asia Pacific (Mumbai)**):
- **CodeDeploy:** Applications → `uc03-bf-app` → Deployments. It shows one deployment per release,
  with its lifecycle hooks.
- **EC2:** Target groups `uc03-bf-blue-tg` and `uc03-bf-green-tg`. Both are healthy.
- **EC2:** Load balancer `uc03-bf-alb` → Listeners. Port 80 points at the live colour.
- **CloudWatch:** Dashboard `uc03-bf-blue-green`; log group `/uc03-bf/app`.
- **CloudTrail:** Event history, event name `ModifyListener`. The user name is
  `gha-switch-<run id>`, which proves the pipeline made the switch.

---

## 2. If something goes wrong

| Problem | What to do |
|---|---|
| `git push` asks you to log in | Sign in to GitHub in the popup |
| A job fails (red ✗) in CI | Say: *"This is CI protecting production. A failed check stops the release."* Show that LIVE still works. |
| A job fails in deploy | LIVE is untouched, because the switch never ran. CodeDeploy is set to roll the idle colour back automatically. This is not yet tested on AWS. |
| A page does not load | Make sure the URL starts with `http://`, not `https://` |
| AWS is unreachable | Use the backup demo (section 8) |

---

## 3. Verified on AWS (evidence)

All of the following were run on 14 Dec 2026 in `ap-south-1` and checked afterwards with the AWS CLI.

| Claim | Evidence |
|---|---|
| Infrastructure is created by Terraform | 67 resources in Terraform state (`terraform state list`) |
| Both servers run and are healthy | Target groups `uc03-bf-blue-tg` and `uc03-bf-green-tg`: `healthy`. CodeDeploy agent and SSM agent are online. |
| CodeDeploy installs releases on the idle colour | Deployments `d-WPV8EZ67M` (green, 1.0.0), `d-31WLJX87M` (blue, 1.1.0) and `d-3AF96397M` (blue, 1.1.0, started by GitHub Actions): all `Succeeded`, with all lifecycle hooks passing |
| The GitHub Actions pipeline works end to end | Run `49168998387`: build, scan and test ✅ → deploy to idle ✅ → approval by Shalu004 ✅ → switch ✅ |
| The switch was made by the pipeline, not by hand | CloudTrail `ModifyListener` at 03:47 IST, user `gha-switch-49168998387` |
| Zero-downtime switch | Probe requesting the LIVE URL continuously: switch green → blue, **239 requests, 0 failed**; rollback blue → green, **280 requests, 0 failed** |
| The idle colour is tested before going live | Before approval, TEST served the new version while LIVE still served the old one |
| Monitoring exists | 4 CloudWatch alarms (state `OK`), dashboard `uc03-bf-blue-green`, app logs in `/uc03-bf/app` (one stream per colour and instance) |
| No secrets in the repository | gitleaks scan of the folder and Git history: no leaks. It also runs in every pipeline build. |
| GitHub cannot be used by other repos | IAM role trust allows only `repo:Shalu004/DevOps_ESE` on `main` or the `production` environment |

The first pipeline run failed at the AWS login. GitHub now sends the repo name with numeric IDs
(`Shalu004@190094198/DevOps_ESE@1495191507`) in the OIDC token. The role's trust policy was updated
to accept that form, and run #2 passed. This is a good real-world debugging story for the viva.

---

## 4. Not verified on AWS

Be honest about these:

| Item | Status |
|---|---|
| A **broken** release on AWS (CodeDeploy automatic rollback) | Designed (`auto_rollback_configuration` on `DEPLOYMENT_FAILURE`), and demonstrated in the local Docker demo. Not triggered on AWS. |
| Alarms firing, SNS email | The alarms exist but have never fired. No alarm email is configured. |
| The **Rollback** GitHub workflow | Run it in rehearsal before claiming it. The same swap script rolled back correctly on AWS when run by hand. |

---

## 5. Known limitations (and what to say)

- **HTTP only.** *"HTTPS through CloudFront is written in `terraform/cdn.tf` and switched off. AWS
  refused CloudFront until the account is verified, which needs an AWS Support case."*
- **CodePipeline and CodeBuild.** *"The AWS-native pipeline is defined in `terraform/cicd.tf`, but
  this account's CodeBuild concurrency quota is 0, and the increase request is pending. GitHub
  Actions runs exactly the same scripts. Switching back needs one Terraform variable."*
- **One server per colour**, to keep cost low. It is not highly available.
- **The IAM user `uc03-dev` has broad permissions.** Least-privilege policies are drafted in
  `docs/iam/` but not applied. The GitHub role itself is least-privilege.
- **The test listener (:8080) is open to the internet**, because the GitHub runner smoke-tests it
  from outside AWS. It can be restricted with `test_listener_cidrs`.
- **No database.** Products are in-memory sample data, and orders are not stored.

**Do not say:** "zero downtime is guaranteed" (we measured 0 failures in two tests), "it is highly
available", or "HTTPS works".

---

## 6. Viva points

### 6.1 AWS services, in the order they are used

**A. Creating the infrastructure (once, `terraform apply` from the laptop with profile `uc03-dev`)**
1. **IAM**: roles for EC2, CodeDeploy, and GitHub Actions (with an OIDC provider)
2. **VPC**: network, 2 public subnets in 2 Availability Zones, internet gateway, and security
   groups. There is no NAT gateway, to save cost.
3. **S3**: private, encrypted bucket for release bundles
4. **Systems Manager**: looks up the latest Amazon Linux 2023 image
5. **EC2 + Auto Scaling**: a launch template and an Auto Scaling group per colour. The boot script
   installs Node 22, the CodeDeploy agent and the CloudWatch agent.
6. **Elastic Load Balancing**: one target group per colour, plus listeners :80 (live) and :8080 (test)
7. **CodeDeploy**: application `uc03-bf-app`, with deployment groups `uc03-bf-blue` and
   `uc03-bf-green`
8. **CloudWatch**: log groups, 4 alarms and a dashboard

**B. Every release (GitHub Actions)**
1. **GitHub** runs CI on a temporary Ubuntu runner (no AWS involved yet)
2. **IAM / STS**: the runner exchanges its OIDC token for 1-hour credentials of role
   `uc03-bf-github-actions`
3. **Elastic Load Balancing**: reads which colour the :80 listener points to. The other colour is idle.
4. **S3**: the release zip is uploaded to `releases/<version>/`
5. **CodeDeploy**: deploys the zip to the idle colour's group. On each server, the agent runs the
   hooks: ApplicationStop → BeforeInstall → AfterInstall → ApplicationStart → ValidateService.
   On failure, it rolls back automatically.
6. **Elastic Load Balancing**: waits until the idle target group is healthy. The runner then
   smoke-tests it through :8080.
7. **GitHub environment `production`**: pauses for manual approval
8. **Elastic Load Balancing**: `ModifyListener` swaps :80 and :8080, checks health, and swaps back
   if the check fails
9. **CloudWatch / CloudTrail**: logs, metrics and the audit trail of the switch

### 6.2 Design decisions
- **Why blue-green?** Customers never reach a half-updated server. The new version is tested first,
  and rollback is a traffic switch (seconds), not a redeploy.
- **Why switch with a listener and not DNS?** A listener change is instant and applies to every user
  at once. DNS switches are slowed down by caching.
- **Why does Terraform ignore listener changes?** The pipeline decides which colour is live, so
  without `ignore_changes = [default_action]` the next `terraform apply` would undo the switch.
- **Why CodeDeploy in-place, `WITHOUT_TRAFFIC_CONTROL`?** CodeDeploy only installs the release on the
  idle colour. Our own switch step controls the traffic, which keeps the switch separate, instant
  and approval-gated.
- **Why OIDC instead of access keys in GitHub secrets?** There is nothing long-lived to leak. The
  credentials last 1 hour and only this repo can obtain them.

### 6.3 Security
- No credentials in code, Terraform, GitHub or the frontend bundle. gitleaks runs on every build.
  `.gitignore` excludes `.env`, keys, `*.tfvars` and `*.tfstate`.
- No SSH and no key pair. Port 3001 accepts traffic only from the ALB security group. Servers may
  only make outbound HTTPS connections.
- IMDSv2 is required and disks are encrypted. The app runs as user `bfapp` in a hardened systemd
  unit (`NoNewPrivileges`, `ProtectSystem=strict`, …).
- The S3 bucket blocks public access, is encrypted and versioned, has a TLS-only policy, and has a
  lifecycle expiry.
- The app sends security headers (CSP, `nosniff`), calculates prices on the server, validates
  input, and limits the request body size.

### 6.4 Monitoring
- App JSON request logs go to `/uc03-bf/app` (stream `<colour>/<instance-id>`). CodeDeploy agent logs
  go to `/uc03-bf/codedeploy-agent`.
- 4 alarms: unhealthy hosts (blue), unhealthy hosts (green), app 5xx errors, and load balancer 5xx
  errors.
- Dashboard `uc03-bf-blue-green`: requests per colour (shows the switch), healthy hosts, 5xx
  errors, recent requests.

### 6.5 Cost
About **$0.076 per hour (≈ $1.83/day)** while running in Mumbai. That covers the ALB (≈ $0.032/h),
2 × t3.micro (≈ $0.022/h), public IPv4 addresses ($0.020/h) and disks. Cost choices: no NAT gateway,
t3.micro, one server per colour, 7-day log retention, and S3 expiry.

### 6.6 Cleanup
`cd terraform; terraform destroy` removes all AWS resources. The bucket is emptied automatically.

---

## 7. Likely viva questions

- **What triggers the pipeline?** A push to `main`, or the **Run workflow** button. GitHub starts the
  run on a fresh GitHub-hosted runner.
- **What if the new version is broken?** CI catches it before AWS. If it only fails on the server,
  CodeDeploy's ValidateService hook fails and the idle colour is rolled back. The switch never
  runs, so LIVE is untouched.
- **What if the problem appears after the switch?** `switch-traffic.sh` re-checks the live
  listener and swaps back automatically. Later, the Rollback workflow swaps back on demand.
- **Is this continuous delivery or continuous deployment?** Continuous delivery. Every change is
  deployed automatically up to the idle environment, and a human approves going live.
- **Why GitHub Actions and not CodePipeline?** Both are built. CodePipeline is blocked by the
  account's CodeBuild quota of 0, so GitHub Actions runs the same scripts.
- **What would you change for production?** ECS Fargate with CodeDeploy blue/green (canary or
  linear traffic shifting), 2+ instances per colour, HTTPS, a real database, and alarms wired to
  automatic rollback.

---

## 8. Backup: local Docker demo (if AWS or the internet fails)

The same blue-green process runs on the laptop with Docker (`local-demo/`, see its README).
Start **Docker Desktop**, then from the project folder:
```powershell
node local-demo/bluegreen.mjs status                         # LIVE http://localhost:8000, TEST http://localhost:8001
node local-demo/bluegreen.mjs release --version 1.4.0        # build checks → deploy to idle → type "yes" to switch
node local-demo/bluegreen.mjs rollback                       # swap back (run once; it is a toggle)
node local-demo/bluegreen.mjs release --version 1.5.0-broken --unhealthy --skip-checks   # failed release: LIVE untouched
```
If `status` says the demo is not running, run `release` twice (e.g. 1.0.0 and 1.1.0), typing `yes`
each time.
