// Small API client for the backend.
// By default requests use relative URLs (e.g. /api/products):
//  - in local development, Vite proxies them to the backend (see vite.config.js);
//  - in AWS, the frontend and API are served from the same load balancer address.
// VITE_API_BASE_URL can override this if the API is ever hosted elsewhere.
const BASE_URL = (import.meta.env.VITE_API_BASE_URL || '').replace(/\/$/, '')

export class ApiError extends Error {
  constructor(message, status, details) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.details = details
  }
}

async function request(path, options = {}) {
  let response
  try {
    response = await fetch(`${BASE_URL}${path}`, {
      ...options,
      headers: { Accept: 'application/json', ...options.headers },
    })
  } catch {
    throw new ApiError('Cannot reach the store server. Please try again.', 0)
  }

  let body = null
  try {
    body = await response.json()
  } catch {
    // Non-JSON response (e.g. a proxy error page); handled below.
  }

  if (!response.ok) {
    const message = body?.error?.message || `The store server is unavailable right now (HTTP ${response.status}).`
    throw new ApiError(message, response.status, body?.error?.details)
  }
  return body
}

export function getProducts() {
  return request('/api/products').then(body => body.products)
}

export function getVersion() {
  return request('/api/version')
}

export function createOrder(order) {
  return request('/api/orders', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(order),
  })
}
