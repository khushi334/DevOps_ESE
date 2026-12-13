// API tests using Node's built-in test runner and fetch (no extra dependencies).
// Each suite starts the app on a random free port (port 0) and stops it afterwards.
import { test, describe, before, after } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createApp } from '../src/app.js'
import { loadConfig } from '../src/config.js'

process.env.LOG_LEVEL = 'silent'

// By default tests run API-only (no storefront), so results don't depend on local build output.
const NO_STATIC_DIR = join(tmpdir(), 'bf-test-no-static-dir-does-not-exist')

async function startServer(envOverrides = {}) {
  const config = loadConfig({
    APP_VERSION: '9.9.9-test',
    DEPLOY_COLOR: 'green',
    NODE_ENV: 'test',
    STATIC_DIR: NO_STATIC_DIR,
    ...envOverrides,
  })
  const app = createApp(config)
  const server = await new Promise(resolve => {
    const s = app.listen(0, () => resolve(s))
  })
  const baseUrl = `http://127.0.0.1:${server.address().port}`
  return { server, baseUrl }
}

function postJson(url, body) {
  return fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  })
}

describe('API', () => {
  let server
  let baseUrl

  before(async () => ({ server, baseUrl } = await startServer()))
  after(() => new Promise(resolve => server.close(resolve)))

  describe('GET /health', () => {
    test('returns 200 with status ok, version and color', async () => {
      const res = await fetch(`${baseUrl}/health`)
      assert.equal(res.status, 200)
      const body = await res.json()
      assert.equal(body.status, 'ok')
      assert.equal(body.version, '9.9.9-test')
      assert.equal(body.color, 'green')
      assert.equal(typeof body.uptimeSeconds, 'number')
      assert.equal(res.headers.get('cache-control'), 'no-store')
    })

    test('sets security headers and hides x-powered-by', async () => {
      const res = await fetch(`${baseUrl}/health`)
      assert.equal(res.headers.get('x-content-type-options'), 'nosniff')
      assert.equal(res.headers.get('x-powered-by'), null)
      assert.ok(res.headers.get('x-request-id'))
    })
  })

  describe('GET /api/version', () => {
    test('reports the configured version, color and environment', async () => {
      const res = await fetch(`${baseUrl}/api/version`)
      assert.equal(res.status, 200)
      const body = await res.json()
      assert.equal(body.version, '9.9.9-test')
      assert.equal(body.color, 'green')
      assert.equal(body.environment, 'test')
      assert.equal(typeof body.commit, 'string')
    })
  })

  describe('GET /api/products', () => {
    test('returns all 8 products', async () => {
      const res = await fetch(`${baseUrl}/api/products`)
      assert.equal(res.status, 200)
      const body = await res.json()
      assert.equal(body.count, 8)
      assert.equal(body.products.length, 8)
      for (const p of body.products) {
        assert.ok(Number.isInteger(p.id))
        assert.ok(['Electronics', 'Fashion', 'Home'].includes(p.category))
        assert.ok(p.price < p.oldPrice)
      }
    })
  })

  describe('GET /api/products/:id', () => {
    test('returns one product', async () => {
      const res = await fetch(`${baseUrl}/api/products/1`)
      assert.equal(res.status, 200)
      const body = await res.json()
      assert.equal(body.product.name, 'Studio Wireless Headphones')
    })

    test('returns 404 for a missing product', async () => {
      const res = await fetch(`${baseUrl}/api/products/999`)
      assert.equal(res.status, 404)
      assert.equal((await res.json()).error.code, 'NOT_FOUND')
    })

    test('returns 400 for a non-numeric id', async () => {
      const res = await fetch(`${baseUrl}/api/products/abc`)
      assert.equal(res.status, 400)
      assert.equal((await res.json()).error.code, 'INVALID_ID')
    })
  })

  describe('POST /api/orders', () => {
    test('accepts a valid order and calculates totals on the server', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, {
        customerName: '  Asha  ',
        items: [{ productId: 1, quantity: 2 }, { productId: 6, quantity: 1 }],
      })
      assert.equal(res.status, 201)
      const body = await res.json()
      assert.equal(body.persisted, false)
      assert.equal(body.demo, true)
      assert.equal(body.order.customerName, 'Asha')
      assert.equal(body.order.subtotal, 2499 * 2 + 999)
      assert.equal(body.order.discount, 0)
      assert.equal(body.order.shipping, 0)
      assert.equal(body.order.total, 5997)
      assert.match(body.order.orderNumber, /^BF-[0-9A-F]{10}$/)
    })

    test('applies BLACK10 (case-insensitive) as a 10% discount', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, {
        customerName: 'Ravi',
        items: [{ productId: 4, quantity: 1 }],
        couponCode: 'black10',
      })
      assert.equal(res.status, 201)
      const { order } = await res.json()
      assert.equal(order.couponApplied, true)
      assert.equal(order.discount, Math.round(3299 * 0.1))
      assert.equal(order.total, 3299 - 330)
    })

    test('ignores client-supplied prices', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, {
        customerName: 'Mallory',
        items: [{ productId: 4, quantity: 1, price: 1 }],
        total: 1,
      })
      const { order } = await res.json()
      assert.equal(order.total, 3299)
    })

    test('rejects an invalid coupon', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, {
        customerName: 'Ravi',
        items: [{ productId: 4, quantity: 1 }],
        couponCode: 'FREE100',
      })
      assert.equal(res.status, 400)
      const body = await res.json()
      assert.equal(body.error.code, 'VALIDATION_ERROR')
      assert.equal(body.error.details[0].field, 'couponCode')
    })

    test('rejects missing name and empty items with field-level errors', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, { customerName: '   ', items: [] })
      assert.equal(res.status, 400)
      const fields = (await res.json()).error.details.map(d => d.field)
      assert.deepEqual(fields.sort(), ['customerName', 'items'])
    })

    test('rejects unknown products, bad quantities and duplicates', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, {
        customerName: 'Ravi',
        items: [
          { productId: 999, quantity: 1 },
          { productId: 2, quantity: 0 },
          { productId: 3, quantity: 1.5 },
          { productId: 5, quantity: 1 },
          { productId: 5, quantity: 1 },
          { productId: '1', quantity: 1 },
        ],
      })
      assert.equal(res.status, 400)
      const fields = (await res.json()).error.details.map(d => d.field)
      assert.deepEqual(fields, [
        'items[0].productId',
        'items[1].quantity',
        'items[2].quantity',
        'items[4].productId',
        'items[5].productId',
      ])
    })

    test('rejects malformed JSON with 400', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, '{"customerName": ')
      assert.equal(res.status, 400)
      assert.equal((await res.json()).error.code, 'INVALID_JSON')
    })

    test('rejects a JSON array body', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, [])
      assert.equal(res.status, 400)
    })

    test('rejects oversized bodies with 413', async () => {
      const res = await postJson(`${baseUrl}/api/orders`, { customerName: 'x'.repeat(20000), items: [] })
      assert.equal(res.status, 413)
    })
  })

  test('unknown routes return a JSON 404', async () => {
    const res = await fetch(`${baseUrl}/api/nope`)
    assert.equal(res.status, 404)
    assert.equal((await res.json()).error.code, 'NOT_FOUND')
  })
})

describe('Simulated broken release (FORCE_UNHEALTHY=true)', () => {
  let server
  let baseUrl

  before(async () => ({ server, baseUrl } = await startServer({ FORCE_UNHEALTHY: 'true' })))
  after(() => new Promise(resolve => server.close(resolve)))

  test('/health returns 503 so the load balancer marks the instance unhealthy', async () => {
    const res = await fetch(`${baseUrl}/health`)
    assert.equal(res.status, 503)
    assert.equal((await res.json()).status, 'unhealthy')
  })
})

describe('Serving the built storefront (STATIC_DIR)', () => {
  let server
  let baseUrl
  let staticDir

  before(async () => {
    staticDir = mkdtempSync(join(tmpdir(), 'bf-static-'))
    mkdirSync(join(staticDir, 'assets'))
    writeFileSync(join(staticDir, 'index.html'), '<!doctype html><title>Black Friday</title><div id="root"></div>')
    writeFileSync(join(staticDir, 'assets', 'index-abc123.js'), 'console.log("app")')
    ;({ server, baseUrl } = await startServer({ STATIC_DIR: staticDir }))
  })
  after(async () => {
    await new Promise(resolve => server.close(resolve))
    rmSync(staticDir, { recursive: true, force: true })
  })

  test('serves index.html at / with no-cache and a CSP header', async () => {
    const res = await fetch(`${baseUrl}/`)
    assert.equal(res.status, 200)
    assert.match(res.headers.get('content-type'), /text\/html/)
    assert.equal(res.headers.get('cache-control'), 'no-cache')
    assert.match(res.headers.get('content-security-policy'), /script-src 'self'/)
    assert.match(await res.text(), /Black Friday/)
  })

  test('serves hashed assets with long-lived immutable caching', async () => {
    const res = await fetch(`${baseUrl}/assets/index-abc123.js`)
    assert.equal(res.status, 200)
    assert.match(res.headers.get('cache-control'), /immutable/)
  })

  test('API routes still work and unknown API routes still return JSON 404', async () => {
    assert.equal((await fetch(`${baseUrl}/api/products`)).status, 200)
    const res = await fetch(`${baseUrl}/api/nope`)
    assert.equal(res.status, 404)
    assert.equal((await res.json()).error.code, 'NOT_FOUND')
  })

  test('does not serve files outside the static folder', async () => {
    const res = await fetch(`${baseUrl}/..%2f..%2fpackage.json`)
    assert.notEqual(res.status, 200)
  })
})

describe('Configuration', () => {
  test('uses safe defaults when no environment variables are set', () => {
    const config = loadConfig({})
    assert.equal(config.port, 3001)
    assert.equal(config.deployColor, 'local')
    assert.equal(config.forceUnhealthy, false)
  })

  test('rejects an invalid PORT', () => {
    assert.throws(() => loadConfig({ PORT: 'abc' }), /Invalid PORT/)
  })
})
