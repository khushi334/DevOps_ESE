// All runtime settings come from environment variables, never from hard-coded values.
// On EC2, the deployment scripts set these per environment (blue or green).
import { readFileSync } from 'node:fs'

const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'))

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
    // APP_VERSION is set by the pipeline (e.g. git commit or build number); falls back to package.json.
    appVersion: env.APP_VERSION || pkg.version,
    // DEPLOY_COLOR identifies which environment this instance belongs to: blue, green, or local.
    deployColor: env.DEPLOY_COLOR || 'local',
    nodeEnv: env.NODE_ENV || 'development',
    // Set to "true" only to simulate a broken release for the rollback demonstration.
    forceUnhealthy: env.FORCE_UNHEALTHY === 'true',
  }
}
