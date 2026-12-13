// Builds the Express application. Kept separate from server.js so tests can start it on any port.
import { randomUUID } from 'node:crypto'
import { existsSync } from 'node:fs'
import { join, sep } from 'node:path'
import express from 'express'
import { products, findProduct } from './data/products.js'
import { validateOrder } from './orders.js'
import { logger } from './logger.js'

function sendError(res, status, code, message, details) {
  const body = { error: { code, message } }
  if (details) body.error.details = details
  return res.status(status).json(body)
}

export function createApp(config) {
  const app = express()
  const startedAt = Date.now()

  app.disable('x-powered-by')
  app.set('trust proxy', 1) // trust exactly one proxy hop: the Application Load Balancer

  // Basic security headers (kept dependency-free).
  // The CSP allows only this site's own scripts, plus Google Fonts used by App.css.
  app.use((req, res, next) => {
    res.set({
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
      'Content-Security-Policy': [
        "default-src 'self'",
        "script-src 'self'",
        "style-src 'self' https://fonts.googleapis.com",
        "font-src 'self' https://fonts.gstatic.com",
        "img-src 'self' data:",
        "connect-src 'self'",
        "object-src 'none'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'none'",
      ].join('; '),
    })
    next()
  })

  // Request ID + one structured log line per request.
  app.use((req, res, next) => {
    const requestId = randomUUID()
    const start = process.hrtime.bigint()
    res.set('X-Request-Id', requestId)
    res.on('finish', () => {
      logger.info('request', {
        requestId,
        method: req.method,
        path: req.path,
        status: res.statusCode,
        durationMs: Number((process.hrtime.bigint() - start) / 1000000n),
        color: config.deployColor,
        version: config.appVersion,
      })
    })
    next()
  })

  app.use(express.json({ limit: '10kb' }))

  // Used by the load balancer health check and deployment validation.
  app.get('/health', (req, res) => {
    const body = {
      status: config.forceUnhealthy ? 'unhealthy' : 'ok',
      version: config.appVersion,
      color: config.deployColor,
      uptimeSeconds: Math.round((Date.now() - startedAt) / 1000),
      timestamp: new Date().toISOString(),
    }
    res.set('Cache-Control', 'no-store')
    res.status(config.forceUnhealthy ? 503 : 200).json(body)
  })

  // Proves which release and which environment (blue/green) served the request.
  app.get('/api/version', (req, res) => {
    res.set('Cache-Control', 'no-store')
    res.json({
      version: config.appVersion,
      color: config.deployColor,
      environment: config.nodeEnv,
      commit: config.commit,
      builtAt: config.builtAt,
    })
  })

  app.get('/api/products', (req, res) => {
    res.json({ products, count: products.length })
  })

  app.get('/api/products/:id', (req, res) => {
    if (!/^\d+$/.test(req.params.id)) {
      return sendError(res, 400, 'INVALID_ID', 'Product id must be a positive integer.')
    }
    const product = findProduct(Number(req.params.id))
    if (!product) return sendError(res, 404, 'NOT_FOUND', `Product ${req.params.id} was not found.`)
    res.json({ product })
  })

  app.post('/api/orders', (req, res) => {
    const result = validateOrder(req.body)
    if (result.errors) {
      return sendError(res, 400, 'VALIDATION_ERROR', 'The order request is invalid.', result.errors)
    }
    logger.info('demo order accepted', {
      orderNumber: result.order.orderNumber,
      itemCount: result.order.items.length,
      total: result.order.total,
    })
    // Demo only: the order is NOT stored and no payment is taken.
    res.status(201).json({ order: result.order, persisted: false, demo: true })
  })

  // Built storefront (frontend/dist), served from the same server as the API so each
  // blue/green instance is one self-contained app behind the load balancer.
  app.locals.staticEnabled = Boolean(config.staticDir && existsSync(join(config.staticDir, 'index.html')))
  if (app.locals.staticEnabled) {
    app.use(express.static(config.staticDir, {
      index: 'index.html',
      setHeaders(res, filePath) {
        // Vite gives files in /assets content-hashed names, so they can be cached forever.
        // index.html must always be re-checked so a new release is picked up immediately.
        const hashed = filePath.includes(`${sep}assets${sep}`)
        res.set('Cache-Control', hashed ? 'public, max-age=31536000, immutable' : 'no-cache')
      },
    }))
  }

  // Unknown routes.
  app.use((req, res) => sendError(res, 404, 'NOT_FOUND', `Route ${req.method} ${req.path} was not found.`))

  // Central error handler: never leak stack traces to clients.
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err.type === 'entity.parse.failed') {
      return sendError(res, 400, 'INVALID_JSON', 'Request body is not valid JSON.')
    }
    if (err.type === 'entity.too.large') {
      return sendError(res, 413, 'PAYLOAD_TOO_LARGE', 'Request body is too large.')
    }
    logger.error('unhandled error', { message: err.message, stack: err.stack })
    return sendError(res, 500, 'INTERNAL_ERROR', 'Something went wrong.')
  })

  return app
}
