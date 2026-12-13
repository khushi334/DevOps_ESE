// Entry point: loads config from the environment and starts listening.
import { createApp } from './app.js'
import { loadConfig } from './config.js'
import { logger } from './logger.js'

const config = loadConfig()
const app = createApp(config)

const server = app.listen(config.port, () => {
  logger.info('server started', {
    port: config.port,
    version: config.appVersion,
    color: config.deployColor,
    environment: config.nodeEnv,
    storefront: app.locals.staticEnabled ? config.staticDir : 'not found (API-only mode)',
  })
})

// Graceful shutdown so in-flight requests finish when CodeDeploy stops the service.
function shutdown(signal) {
  logger.info('shutting down', { signal })
  server.close(() => process.exit(0))
  setTimeout(() => process.exit(1), 10000).unref()
}
process.on('SIGTERM', () => shutdown('SIGTERM'))
process.on('SIGINT', () => shutdown('SIGINT'))
