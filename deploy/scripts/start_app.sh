#!/bin/bash
# ApplicationStart: start (or restart) the service and enable it on reboot.
set -euo pipefail
source "$(dirname "$0")/common.sh"

systemctl enable "$APP_NAME"
systemctl restart "$APP_NAME"
log "Started ${APP_NAME} service"
