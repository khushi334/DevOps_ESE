#!/bin/bash
# BeforeInstall: prepare the instance (runtime, service user, folders) before files are copied.
set -euo pipefail
source "$(dirname "$0")/common.sh"

# 1. Node.js 22 runtime (Amazon Linux 2023 package "nodejs22" provides /usr/bin/node-22).
#    npm is not needed: production dependencies are already inside the deployment package.
if [ ! -x "$NODE_BIN" ]; then
  log "Installing Node.js 22"
  # Weak dependencies (npm, docs, extra locales) are not needed to run the app.
  dnf install -y --setopt=install_weak_deps=False nodejs22
fi
node_version="$("$NODE_BIN" --version)"
case "$node_version" in
  v22.*) log "Node.js ${node_version} is available" ;;
  *) log "ERROR: expected Node.js v22, found ${node_version}" >&2; exit 1 ;;
esac

# 2. Dedicated, unprivileged user that runs the app (no login shell, no home directory).
if ! id -u "$APP_USER" >/dev/null 2>&1; then
  log "Creating system user ${APP_USER}"
  useradd --system --no-create-home --shell /sbin/nologin "$APP_USER"
fi

# 3. Folders. The old release is removed so no stale files survive into the new one.
rm -rf "$APP_DIR"
mkdir -p "$(dirname "$APP_DIR")" "$ENV_DIR" "$LOG_DIR"
chown "$APP_USER:$APP_USER" "$LOG_DIR"
chmod 750 "$LOG_DIR"
log "Instance prepared"
