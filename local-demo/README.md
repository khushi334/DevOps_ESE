# Local blue-green demo (Docker)

The AWS version of this pipeline is fully defined in `terraform/`, `buildspec.yml`, `appspec.yml`,
`deploy/` and `pipeline/`. It has **not** been deployed: the AWS account used for this project
sits in an AWS Organization whose service control policy denies the EC2 and SSM calls the
infrastructure needs (`ec2:DescribeAvailabilityZones`, `ssm:GetParameter`), in every region tried.

This folder runs the same blue-green process on one machine with Docker, using the same
application package, the same build checks and the same deployment rules:

| AWS design                                   | Local demo                                           |
|----------------------------------------------|------------------------------------------------------|
| ALB listener :80 → LIVE colour               | router (nginx) `http://localhost:8000` → LIVE colour |
| ALB listener :8080 → IDLE colour (testing)   | router (nginx) `http://localhost:8001` → IDLE colour |
| Blue / green Auto Scaling groups             | containers `bf-blue` / `bf-green`                    |
| CodeBuild: audit, lint, tests, package       | Stages 2–3 (same npm scripts, `scripts/package.mjs`) |
| CodeDeploy to idle + `validate_service.sh`   | Stage 4 (same four checks)                           |
| CodeDeploy automatic rollback                | Failed release removed, previous idle release restored |
| CodePipeline manual approval                 | Stage 5: type `yes`                                  |
| `switch-traffic.sh` (pipeline / rollback)    | Stage 6 and `rollback`: pre-check, switch, verify, auto-revert |

No AWS access and no credentials are used.

## Before the demo

- Docker Desktop is running.
- Open a terminal in the project folder (`ese_DEVOPS`).
- Start clean: `node local-demo/bluegreen.mjs down`

## Demo script

1. **First release → GREEN goes live.**
   `node local-demo/bluegreen.mjs release`
   The stages run in order. At *Manual approval*, open <http://localhost:8001>, scroll to
   the footer (`GREEN · V1.0.0+<commit>`), then type `yes`. Open <http://localhost:8000>:
   the live site is now GREEN.
   After this first switch, <http://localhost:8001> shows *"BLUE environment: no release
   running"* (HTTP 502). That is expected: BLUE is now the idle side and nothing has been
   deployed to it yet. The next release goes there.

2. **Second release → deployed to BLUE while GREEN keeps serving customers.**
   `node local-demo/bluegreen.mjs release --version 1.1.0 --skip-checks`
   Before approving, show that <http://localhost:8000> is still GREEN 1.0.0 and
   <http://localhost:8001> is BLUE 1.1.0. Type `yes`. Live is now BLUE 1.1.0.

3. **Rollback in seconds.**
   `node local-demo/bluegreen.mjs rollback`
   Live is GREEN 1.0.0 again; nothing is rebuilt or redeployed, only the router changes.

4. **A broken release never reaches customers.**
   `node local-demo/bluegreen.mjs release --version 1.2.0 --unhealthy --skip-checks`
   `/health` returns 503, validation fails after 30 seconds of retries, the failed release is
   removed, the previous idle release is restored, and LIVE is untouched.
   (Same effect as setting `FORCE_UNHEALTHY=true` in `deploy/release.env`.)

5. `node local-demo/bluegreen.mjs status` shows LIVE/TEST colour, version and health at any time.

6. Afterwards: `node local-demo/bluegreen.mjs down` (add `--images` to delete the built images).

`--skip-checks` only skips the audit/lint/test stage to save time after the first release
has shown it. `--yes` approves without asking (for rehearsals).

## If something goes wrong

- **"Is Docker Desktop running?"**: start Docker Desktop and wait until it says *running*.
- **Port in use**: choose other ports, e.g. in PowerShell
  `$env:BF_LIVE_PORT=8100; $env:BF_TEST_PORT=8101`, then run `down` and `release` again.
- **`npm audit` fails** because a new advisory was published: that is the build check doing its
  job. For the demo, explain it and re-run with `--skip-checks`.
- **gitleaks** runs only if it is installed and on `PATH`; otherwise the script says it skipped
  the secret scan (CodeBuild runs it in AWS).
