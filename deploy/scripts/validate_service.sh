#!/bin/bash
# ValidateService: prove the new release works on this instance BEFORE it can receive traffic.
# A non-zero exit fails the CodeDeploy deployment, which stops the pipeline (no traffic switch).
set -euo pipefail
source "$(dirname "$0")/common.sh"

base="http://127.0.0.1:${APP_PORT}"
expected_color="$(deploy_color)"
expected_version="$("$NODE_BIN" -p "require('${APP_DIR}/version.json').version")"

fail() {
  log "VALIDATION FAILED: $*" >&2
  log "Last service log lines:" >&2
  tail -n 20 "${LOG_DIR}/app.log" >&2 || true
  exit 1
}

# 1. Health check, with retries while the app starts.
healthy="false"
for attempt in $(seq 1 30); do
  if curl -fsS --max-time 2 "${base}/health" >/dev/null 2>&1; then
    healthy="true"
    break
  fi
  log "Waiting for /health (attempt ${attempt}/30)"
  sleep 2
done
[ "$healthy" = "true" ] || fail "/health did not return 200 within 60 seconds"
log "/health OK"

# 2. The running app reports the release and colour we just deployed.
version_json="$(curl -fsS --max-time 5 "${base}/api/version")" || fail "/api/version request failed"
actual_version="$(echo "$version_json" | "$NODE_BIN" -p "JSON.parse(require('fs').readFileSync(0,'utf8')).version")"
actual_color="$(echo "$version_json" | "$NODE_BIN" -p "JSON.parse(require('fs').readFileSync(0,'utf8')).color")"
[ "$actual_version" = "$expected_version" ] || fail "version is '${actual_version}', expected '${expected_version}'"
[ "$actual_color" = "$expected_color" ] || fail "color is '${actual_color}', expected '${expected_color}'"
log "/api/version OK (${actual_version}, ${actual_color})"

# 3. Product API returns data.
count="$(curl -fsS --max-time 5 "${base}/api/products" | "$NODE_BIN" -p "JSON.parse(require('fs').readFileSync(0,'utf8')).count")" \
  || fail "/api/products request failed"
[ "$count" -gt 0 ] || fail "/api/products returned no products"
log "/api/products OK (${count} products)"

# 4. Storefront page is served.
curl -fsS --max-time 5 "${base}/" | grep -q '<div id="root">' || fail "storefront page not served"
log "Storefront OK"

log "VALIDATION PASSED: ${actual_version} is healthy on ${expected_color}"
