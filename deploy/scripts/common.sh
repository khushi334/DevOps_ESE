#!/bin/bash
# Shared settings for the CodeDeploy hook scripts. Sourced, not executed.

APP_NAME="blackfriday"
APP_USER="bfapp"
APP_DIR="/opt/blackfriday/app"
ENV_DIR="/etc/blackfriday"
ENV_FILE="${ENV_DIR}/app.env"
LOG_DIR="/var/log/blackfriday"
SERVICE_FILE="/etc/systemd/system/${APP_NAME}.service"
APP_PORT="3001"
NODE_BIN="/usr/bin/node-22"

# Folder of the unpacked deployment bundle (this file lives in <bundle>/deploy/scripts).
BUNDLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

log() {
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] [${LIFECYCLE_EVENT:-manual}] $*"
}

# Works out blue/green from the CodeDeploy deployment group name (e.g. "bf-blue").
deploy_color() {
  local group
  group="$(echo "${DEPLOYMENT_GROUP_NAME:-}" | tr '[:upper:]' '[:lower:]')"
  case "$group" in
    *blue*) echo "blue" ;;
    *green*) echo "green" ;;
    *)
      log "ERROR: cannot tell blue/green from DEPLOYMENT_GROUP_NAME='${DEPLOYMENT_GROUP_NAME:-}'" >&2
      return 1
      ;;
  esac
}
