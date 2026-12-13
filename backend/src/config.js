// All runtime settings come from environment variables, never from hard-coded values.
// On EC2, the deployment scripts set these per environment (blue or green).
import { existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'))

// version.json is written by scripts/package.mjs during the CodeBuild build. It records the
// exact release (package version + git commit) inside the deployment package itself.
// It does not exist during local development.
const VERSION_FILE = new URL('../version.json', import.meta.url)
const buildInfo = existsSync(VERSION_FILE) ? JSON.parse(readFileSync(VERSION_FILE, 'utf8')) : {}
// Where the built storefront (frontend/dist) is placed inside the deployment package.
const DEFAULT_STATIC_DIR = fileURLToPath(new URL('../public', import.meta.url))

function parsePort(value, fallback) {
  if (value === undefined || value === '') return fallback
  const port = Number(value)
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`Invalid PORT value: "${value}"`)
  }
  return port
}

export function loadConfig(env = process.env) {
  return {
    port: parsePort(env.PORT, 3001),
    // Priority: APP_VERSION env var → version.json from the build → package.json.
    appVersion: env.APP_VERSION || buildInfo.version || pkg.version,
    commit: buildInfo.commit || 'local',
    builtAt: buildInfo.builtAt || null,
    // DEPLOY_COLOR identifies which environment this instance belongs to: blue, green, or local.
    deployColor: env.DEPLOY_COLOR || 'local',
    nodeEnv: env.NODE_ENV || 'development',
    // Set to "true" only to simulate a broken release for the rollback demonstration.
    forceUnhealthy: env.FORCE_UNHEALTHY === 'true',
    // Folder containing the built frontend. If it has no index.html, the server runs API-only.
    staticDir: env.STATIC_DIR ? resolve(env.STATIC_DIR) : DEFAULT_STATIC_DIR,
  }
}
