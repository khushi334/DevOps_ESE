#!/bin/bash
# Pipeline stage "DeployToIdle" (runs in CodeBuild).
#
# 1. Ask the load balancer which environment is LIVE (listener :80) and which is IDLE (:8080).
# 2. Upload the release bundle to S3 and start a CodeDeploy deployment to the IDLE group only.
# 3. Wait for CodeDeploy (whose ValidateService hook checks the app on each instance).
# 4. Wait until the load balancer reports the idle targets healthy.
# 5. Test the release from OUTSIDE, through the test listener, exactly as a user would.
# Results are written to /tmp/outputs.env and exported as pipeline variables for the approval step.
set -euo pipefail

log() { echo "[deploy-idle] $*"; }
fail() { echo "[deploy-idle] ERROR: $*" >&2; exit 1; }

for name in LIVE_LISTENER_ARN TEST_LISTENER_ARN TG_BLUE_ARN TG_GREEN_ARN ALB_DNS TEST_PORT \
            CODEDEPLOY_APP DG_BLUE DG_GREEN RELEASE_BUCKET CODEBUILD_SRC_DIR; do
  [ -n "${!name:-}" ] || fail "environment variable $name is not set"
done
for tool in jq zip curl; do
  command -v "$tool" >/dev/null 2>&1 || dnf install -y -q "$tool"
done

listener_target_group() {
  aws elbv2 describe-listeners --listener-arns "$1" \
    --query 'Listeners[0].DefaultActions[0].TargetGroupArn' --output text
}
color_of() {
  case "$1" in
    "$TG_BLUE_ARN") echo blue ;;
    "$TG_GREEN_ARN") echo green ;;
    *) echo unknown ;;
  esac
}

# ---- 1. Which environment is idle? ----
live_tg="$(listener_target_group "$LIVE_LISTENER_ARN")"
test_tg="$(listener_target_group "$TEST_LISTENER_ARN")"
live_color="$(color_of "$live_tg")"
idle_color="$(color_of "$test_tg")"
[ "$live_color" != unknown ] && [ "$idle_color" != unknown ] || fail "listeners point to unexpected target groups"
[ "$live_color" != "$idle_color" ] || fail "live and test listeners point to the same environment ($live_color)"
log "LIVE environment: ${live_color}   IDLE environment (deploy target): ${idle_color}"

if [ "$idle_color" = blue ]; then deployment_group="$DG_BLUE"; else deployment_group="$DG_GREEN"; fi

# ---- 2. Upload the bundle and start the deployment ----
bundle_dir="$CODEBUILD_SRC_DIR"
[ -f "${bundle_dir}/appspec.yml" ] || fail "appspec.yml not found in the build output"
app_version="$(jq -r '.version' "${bundle_dir}/app/version.json")"
log "Release to deploy: ${app_version}"

chmod +x "${bundle_dir}"/deploy/scripts/*.sh # hook scripts must be executable on the instance
(cd "$bundle_dir" && zip -qr /tmp/release.zip .)
key="releases/${app_version//+/_}/build-${CODEBUILD_BUILD_NUMBER:-0}.zip"
aws s3 cp /tmp/release.zip "s3://${RELEASE_BUCKET}/${key}" --only-show-errors
log "Uploaded bundle to s3://${RELEASE_BUCKET}/${key}"

deployment_id="$(aws deploy create-deployment \
  --application-name "$CODEDEPLOY_APP" \
  --deployment-group-name "$deployment_group" \
  --s3-location "bucket=${RELEASE_BUCKET},key=${key},bundleType=zip" \
  --description "Release ${app_version} to ${idle_color} (pipeline build ${CODEBUILD_BUILD_NUMBER:-?})" \
  --query deploymentId --output text)"
log "Started CodeDeploy deployment ${deployment_id} to group ${deployment_group}"

# ---- 3. Wait for CodeDeploy ----
if ! aws deploy wait deployment-successful --deployment-id "$deployment_id"; then
  log "CodeDeploy deployment ${deployment_id} did NOT succeed:"
  aws deploy get-deployment --deployment-id "$deployment_id" \
    --query 'deploymentInfo.{status:status,error:errorInformation,rollback:rollbackInfo}' --output json || true
  fail "deployment to ${idle_color} failed - live traffic was NOT switched and stays on ${live_color}"
fi
log "CodeDeploy deployment succeeded"

# ---- 4. Load balancer health ----
log "Waiting for the ${idle_color} target group to report healthy..."
aws elbv2 wait target-in-service --target-group-arn "$test_tg" \
  || fail "${idle_color} targets did not become healthy in the load balancer"
log "Load balancer reports ${idle_color} targets healthy"

# ---- 5. External smoke tests through the test listener ----
test_url="http://${ALB_DNS}:${TEST_PORT}"
version_json=""
for attempt in $(seq 1 12); do
  version_json="$(curl -fsS --max-time 5 "${test_url}/api/version" || true)"
  if [ "$(echo "$version_json" | jq -r '.version' 2>/dev/null)" = "$app_version" ]; then break; fi
  log "Test listener not serving ${app_version} yet (attempt ${attempt}/12)"
  sleep 5
done
[ "$(echo "$version_json" | jq -r '.version')" = "$app_version" ] || fail "test listener does not serve ${app_version}"
[ "$(echo "$version_json" | jq -r '.color')" = "$idle_color" ] || fail "test listener is not serving the ${idle_color} environment"
curl -fsS --max-time 5 "${test_url}/health" >/dev/null || fail "/health failed via test listener"
count="$(curl -fsS --max-time 5 "${test_url}/api/products" | jq -r '.count')"
[ "$count" -gt 0 ] || fail "/api/products returned no products via test listener"
curl -fsS --max-time 5 "${test_url}/" | grep -q '<div id="root">' || fail "storefront page not served via test listener"
log "Smoke tests passed via ${test_url}: version ${app_version}, color ${idle_color}, ${count} products"

cat > /tmp/outputs.env <<EOF
export IDLE_COLOR='${idle_color}'
export APP_VERSION='${app_version}'
export TEST_URL='${test_url}'
export DEPLOYMENT_ID='${deployment_id}'
EOF
log "Release ${app_version} is ready on ${idle_color}. Waiting for manual approval to switch live traffic."
