#!/bin/bash
# ApplicationStop: stop the running version (if any) before the new one is installed.
# Note: CodeDeploy runs this hook from the PREVIOUS successful revision's bundle.
set -euo pipefail
source "$(dirname "$0")/common.sh"

if systemctl list-unit-files "${APP_NAME}.service" >/dev/null 2>&1 \
  && systemctl is-active --quiet "${APP_NAME}"; then
  log "Stopping ${APP_NAME} service"
  systemctl stop "${APP_NAME}"
else
  log "${APP_NAME} service is not running; nothing to stop"
fi
