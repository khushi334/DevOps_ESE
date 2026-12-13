// Order validation and pricing. Prices are always calculated on the server from the
// catalogue, so a client cannot change what it pays by editing the request.
import { randomBytes } from 'node:crypto'
import { findProduct } from './data/products.js'

export const COUPON_CODE = 'BLACK10'
export const COUPON_RATE = 0.1
export const FREE_SHIPPING_FROM = 999
export const SHIPPING_FEE = 79
const MAX_LINES = 20
const MAX_QUANTITY = 10
const MAX_NAME_LENGTH = 60

// Returns { errors: [...] } or { order: {...} }.
export function validateOrder(body) {
  const errors = []

  if (body === null || typeof body !== 'object' || Array.isArray(body)) {
    return { errors: [{ field: 'body', message: 'Request body must be a JSON object.' }] }
  }

  const { customerName, items, couponCode } = body

  const name = typeof customerName === 'string' ? customerName.trim() : ''
  if (!name) {
    errors.push({ field: 'customerName', message: 'customerName is required.' })
  } else if (name.length > MAX_NAME_LENGTH) {
    errors.push({ field: 'customerName', message: `customerName must be at most ${MAX_NAME_LENGTH} characters.` })
  }

  const lines = []
  if (!Array.isArray(items) || items.length === 0) {
    errors.push({ field: 'items', message: 'items must be a non-empty array.' })
  } else if (items.length > MAX_LINES) {
    errors.push({ field: 'items', message: `items can contain at most ${MAX_LINES} entries.` })
  } else {
    const seen = new Set()
    items.forEach((item, index) => {
      const field = `items[${index}]`
      const productId = item?.productId
      const quantity = item?.quantity
      if (!Number.isInteger(productId)) {
        errors.push({ field: `${field}.productId`, message: 'productId must be an integer.' })
        return
      }
      const product = findProduct(productId)
      if (!product) {
        errors.push({ field: `${field}.productId`, message: `Product ${productId} does not exist.` })
        return
      }
      if (seen.has(productId)) {
        errors.push({ field: `${field}.productId`, message: `Product ${productId} is listed more than once.` })
        return
      }
      seen.add(productId)
      if (!Number.isInteger(quantity) || quantity < 1 || quantity > MAX_QUANTITY) {
        errors.push({ field: `${field}.quantity`, message: `quantity must be an integer from 1 to ${MAX_QUANTITY}.` })
        return
      }
      lines.push({ productId, name: product.name, unitPrice: product.price, quantity, lineTotal: product.price * quantity })
    })
  }

  let couponApplied = false
  if (couponCode !== undefined && couponCode !== null && couponCode !== '') {
    if (typeof couponCode !== 'string' || couponCode.trim().toUpperCase() !== COUPON_CODE) {
      errors.push({ field: 'couponCode', message: 'Coupon code is not valid.' })
    } else {
      couponApplied = true
    }
  }

  if (errors.length > 0) return { errors }

  const subtotal = lines.reduce((sum, line) => sum + line.lineTotal, 0)
  const discount = couponApplied ? Math.round(subtotal * COUPON_RATE) : 0
  const shipping = subtotal >= FREE_SHIPPING_FROM ? 0 : SHIPPING_FEE
  const total = subtotal - discount + shipping

  return {
    order: {
      orderNumber: `BF-${Date.now().toString().slice(-6)}${randomBytes(2).toString('hex').toUpperCase()}`,
      customerName: name,
      items: lines,
      couponApplied,
      subtotal,
      discount,
      shipping,
      total,
      currency: 'INR',
    },
  }
}
