#!/bin/bash
# AfterInstall: configure the newly copied release (environment, permissions, systemd service).
set -euo pipefail
source "$(dirname "$0")/common.sh"

color="$(deploy_color)"
version="$("$NODE_BIN" -p "require('${APP_DIR}/version.json').version")"
log "Configuring release ${version} for the ${color} environment"

# Release flags come from deploy/release.env in the repository. Only known keys with
# known values are accepted, so this file can never inject arbitrary settings.
force_unhealthy="false"
release_env="${BUNDLE_DIR}/deploy/release.env"
if [ -f "$release_env" ]; then
  while IFS='=' read -r key value; do
    key="$(echo "$key" | tr -d '[:space:]')"
    value="$(echo "${value:-}" | tr -d '[:space:]')"
    case "$key" in
      ''|'#'*) continue ;;
      FORCE_UNHEALTHY)
        case "$value" in
          true|false) force_unhealthy="$value" ;;
          *) log "ERROR: FORCE_UNHEALTHY must be true or false" >&2; exit 1 ;;
        esac
        ;;
      *) log "ERROR: unknown key '${key}' in release.env" >&2; exit 1 ;;
    esac
  done < "$release_env"
fi
if [ "$force_unhealthy" = "true" ]; then
  log "WARNING: FORCE_UNHEALTHY=true - this release is deliberately broken (rollback demo)"
fi

# Environment file read by systemd. No secrets are stored here.
cat > "$ENV_FILE" <<EOF
NODE_ENV=production
PORT=${APP_PORT}
DEPLOY_COLOR=${color}
FORCE_UNHEALTHY=${force_unhealthy}
EOF
chown root:"$APP_USER" "$ENV_FILE"
chmod 640 "$ENV_FILE"

# Code is owned by root and read-only for the app user, so a compromised app cannot modify itself.
chown -R root:root "$APP_DIR"
chmod -R u=rwX,go=rX "$APP_DIR"

# systemd service definition and log rotation.
install -m 644 "${BUNDLE_DIR}/deploy/blackfriday.service" "$SERVICE_FILE"
install -m 644 "${BUNDLE_DIR}/deploy/logrotate.conf" "/etc/logrotate.d/${APP_NAME}"
systemctl daemon-reload
log "Release configured"
