#!/bin/bash
# Traffic switch (runs in CodeBuild).
#
#   MODE=pipeline  (after manual approval) - make the tested idle environment live.
#   MODE=rollback  (run manually)          - make the previous environment live again.
#
# Both modes do the same safe swap of the load balancer listeners:
#   1. Refuse to continue unless the environment we switch TO is healthy.
#   2. (pipeline mode) Refuse unless it serves exactly the release that was built and approved.
#   3. Swap: live listener :80 <-> test listener :8080 target groups.
#   4. Verify the live site now serves the new environment. If not, swap back automatically.
set -euo pipefail

MODE="${MODE:-pipeline}"
log() { echo "[switch-traffic:${MODE}] $*"; }
fail() { echo "[switch-traffic:${MODE}] ERROR: $*" >&2; exit 1; }

for name in LIVE_LISTENER_ARN TEST_LISTENER_ARN TG_BLUE_ARN TG_GREEN_ARN ALB_DNS TEST_PORT; do
  [ -n "${!name:-}" ] || fail "environment variable $name is not set"
done
case "$MODE" in pipeline|rollback) ;; *) fail "MODE must be pipeline or rollback" ;; esac
for tool in jq curl; do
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
point_listener() { # <listener-arn> <target-group-arn>
  aws elbv2 modify-listener --listener-arn "$1" \
    --default-actions "Type=forward,TargetGroupArn=$2" >/dev/null
}
version_field() { # <url> <field>
  curl -fsS --max-time 5 "$1/api/version" 2>/dev/null | jq -r ".$2" 2>/dev/null || echo "unavailable"
}

live_url="http://${ALB_DNS}"
test_url="http://${ALB_DNS}:${TEST_PORT}"

old_live_tg="$(listener_target_group "$LIVE_LISTENER_ARN")"
new_live_tg="$(listener_target_group "$TEST_LISTENER_ARN")"
old_color="$(color_of "$old_live_tg")"
new_color="$(color_of "$new_live_tg")"
[ "$old_color" != unknown ] && [ "$new_color" != unknown ] || fail "listeners point to unexpected target groups"
[ "$old_color" != "$new_color" ] || fail "both listeners point to ${old_color}"

old_version="$(version_field "$live_url" version)"
new_version="$(version_field "$test_url" version)"
log "Current LIVE : ${old_color} (${old_version})"
log "Switching TO : ${new_color} (${new_version})"

# ---- 1. Target environment must be healthy ----
states="$(aws elbv2 describe-target-health --target-group-arn "$new_live_tg" \
  --query 'TargetHealthDescriptions[].TargetHealth.State' --output text)"
[ -n "$states" ] && [ "$states" != "None" ] || fail "${new_color} has no registered targets - refusing to switch"
for state in $states; do
  [ "$state" = healthy ] || fail "${new_color} target state is '${state}' - refusing to switch to an unhealthy environment"
done
log "${new_color} targets are healthy (${states})"

# ---- 2. Pipeline mode: it must be the approved release ----
if [ "$MODE" = pipeline ]; then
  expected="$(jq -r '.version' "${CODEBUILD_SRC_DIR}/app/version.json")"
  [ "$new_version" = "$expected" ] || fail "${new_color} serves '${new_version}', but the approved release is '${expected}'"
  log "${new_color} serves the approved release ${expected}"
fi

# ---- 3. Swap the listeners ----
point_listener "$LIVE_LISTENER_ARN" "$new_live_tg"
point_listener "$TEST_LISTENER_ARN" "$old_live_tg"
log "Listeners swapped: :80 -> ${new_color}, :${TEST_PORT} -> ${old_color}"

# ---- 4. Verify the live site; undo the swap if it does not serve the new environment ----
verified=false
for attempt in $(seq 1 12); do
  if [ "$(version_field "$live_url" color)" = "$new_color" ]; then verified=true; break; fi
  log "Live site not yet serving ${new_color} (attempt ${attempt}/12)"
  sleep 5
done
if [ "$verified" != true ]; then
  log "Verification failed - restoring previous routing"
  point_listener "$LIVE_LISTENER_ARN" "$old_live_tg"
  point_listener "$TEST_LISTENER_ARN" "$new_live_tg"
  fail "live site did not serve ${new_color}; traffic restored to ${old_color}"
fi

live_version="$(version_field "$live_url" version)"
log "SUCCESS: ${live_url} is now served by ${new_color} (${live_version}). Previous: ${old_color} (${old_version})"

cat > /tmp/outputs.env <<EOF
export LIVE_COLOR='${new_color}'
export LIVE_VERSION='${live_version}'
export PREVIOUS_COLOR='${old_color}'
EOF
