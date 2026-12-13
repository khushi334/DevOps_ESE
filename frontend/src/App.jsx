import { useEffect, useMemo, useState } from 'react'
import { createOrder, getProducts, getVersion } from './api.js'
import './App.css'

const symbols = {
  headphones: '🎧',
  sneakers: '👟',
  lamp: '💡',
  watch: '⌚',
  bag: '🎒',
  coffee: '☕',
  speaker: '🔊',
  jacket: '🧥',
}

const money = amount =>
  new Intl.NumberFormat('en-IN', {
    style: 'currency',
    currency: 'INR',
    maximumFractionDigits: 0,
  }).format(amount)

function App() {
  // Product catalogue comes from the backend: GET /api/products
  const [products, setProducts] = useState([])
  const [catalogStatus, setCatalogStatus] = useState('loading') // loading | ready | error
  const [catalogError, setCatalogError] = useState('')
  const [reloadKey, setReloadKey] = useState(0)
  // Live deployment info from the backend: GET /api/version
  const [deployment, setDeployment] = useState(null)
  const [deploymentStatus, setDeploymentStatus] = useState('loading') // loading | ready | error
  const [submitting, setSubmitting] = useState(false)
  const [orderError, setOrderError] = useState('')
  const [orderTotal, setOrderTotal] = useState(null)
  const [cart, setCart] = useState({})
  const [category, setCategory] = useState('All')
  const [search, setSearch] = useState('')
  const [sort, setSort] = useState('featured')
  const [coupon, setCoupon] = useState('')
  const [appliedCoupon, setAppliedCoupon] = useState(false)
  const [message, setMessage] = useState('')
  const [checkout, setCheckout] = useState(false)
  const [customerName, setCustomerName] = useState('')
  const [orderPlaced, setOrderPlaced] = useState(false)
  const [orderNumber, setOrderNumber] = useState('')

  useEffect(() => {
    let active = true
    getProducts()
      .then(items => {
        if (!active) return
        setProducts(items)
        setCatalogStatus('ready')
      })
      .catch(error => {
        if (!active) return
        setCatalogError(error.message)
        setCatalogStatus('error')
      })
    return () => { active = false }
  }, [reloadKey])

  useEffect(() => {
    let active = true
    getVersion()
      .then(info => {
        if (!active) return
        setDeployment(info)
        setDeploymentStatus('ready')
      })
      .catch(() => {
        if (active) setDeploymentStatus('error')
      })
    return () => { active = false }
  }, [reloadKey])

  function retryCatalog() {
    setCatalogStatus('loading')
    setDeploymentStatus('loading')
    setReloadKey(key => key + 1)
  }

  const cartCount = Object.values(cart).reduce((sum, qty) => sum + qty, 0)

  const filteredProducts = useMemo(() => {
    let result = products.filter(product => {
      const matchesCategory =
        category === 'All' || product.category === category
      const matchesSearch = product.name
        .toLowerCase()
        .includes(search.toLowerCase())
      return matchesCategory && matchesSearch
    })

    if (sort === 'low') result = [...result].sort((a, b) => a.price - b.price)
    if (sort === 'high') result = [...result].sort((a, b) => b.price - a.price)
    if (sort === 'rating') result = [...result].sort((a, b) => b.rating - a.rating)

    return result
  }, [products, category, search, sort])

  const subtotal = products.reduce(
    (sum, product) => sum + product.price * (cart[product.id] || 0),
    0,
  )
  const discount = appliedCoupon ? Math.round(subtotal * 0.1) : 0
  const total = subtotal - discount
  const cartProducts = products.filter(product => cart[product.id])

  function addToCart(product) {
    setCart(previous => ({
      ...previous,
      [product.id]: (previous[product.id] || 0) + 1,
    }))
    setMessage(`${product.name} added to your bag.`)
    setOrderPlaced(false)
  }

  function changeQuantity(id, amount) {
    setCart(previous => {
      const next = { ...previous }
      next[id] = Math.max(0, (next[id] || 0) + amount)
      if (next[id] === 0) delete next[id]
      return next
    })
    setAppliedCoupon(false)
    setMessage('')
  }

  function applyCoupon() {
    if (coupon.trim().toUpperCase() === 'BLACK10') {
      if (subtotal === 0) {
        setMessage('Add a product to your bag before applying a coupon.')
        return
      }
      setAppliedCoupon(true)
      setMessage('BLACK10 applied! You saved 10% on your order.')
    } else {
      setAppliedCoupon(false)
      setMessage('That code is not valid. Try BLACK10.')
    }
  }

  // Sends the order to POST /api/orders. The server validates it and calculates the
  // real total; nothing is stored and no payment is taken (demo checkout).
  async function placeOrder(event) {
    event.preventDefault()
    if (!customerName.trim() || cartCount === 0 || submitting) return
    setSubmitting(true)
    setOrderError('')
    try {
      const { order } = await createOrder({
        customerName: customerName.trim(),
        items: Object.entries(cart).map(([id, quantity]) => ({ productId: Number(id), quantity })),
        couponCode: appliedCoupon ? 'BLACK10' : undefined,
      })
      setOrderNumber(order.orderNumber)
      setOrderTotal(order.total)
      setOrderPlaced(true)
      setCheckout(false)
      setCart({})
      setCoupon('')
      setAppliedCoupon(false)
      setMessage('')
    } catch (error) {
      const detail = error.details?.[0]?.message
      setOrderError(detail ? `${error.message} ${detail}` : error.message)
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <div className="store">
      <div className="announcement">
        THE BIGGEST SALE OF THE SEASON <span>—</span> UP TO 50% OFF
      </div>

      <header className="navbar">
        <a className="brand" href="#home" aria-label="Black Friday home">
          <span className="brand-mark">B.</span>
          <span>black<span className="brand-light">friday</span></span>
        </a>

        <nav className="nav-links">
          <a href="#home">Home</a>
          <a href="#products">Shop all</a>
          <a href="#story">Our story</a>
        </nav>

        <button
          className="cart-button"
          onClick={() => document.getElementById('cart')?.scrollIntoView({ behavior: 'smooth' })}
        >
          Bag <span className="cart-count">{cartCount}</span>
        </button>
      </header>

      <main>
        <section className="hero" id="home">
          <div className="hero-copy">
            <div className="eyebrow"><span className="live-dot" /> THE SALE IS LIVE</div>
            <h1>Good things.<br />Better <em>prices.</em></h1>
            <p className="hero-description">
              Your wishlist called. It said now is the time.
              Discover thoughtful finds at prices worth celebrating.
            </p>
            <div className="hero-actions">
              <a className="primary-button" href="#products">Shop the sale <span>↗</span></a>
              <span className="hero-note">Limited-time prices. No regrets.</span>
            </div>
            <div className="hero-stats">
              <div><strong>50%</strong><span>Up to savings</span></div>
              <div><strong>08</strong><span>Curated essentials</span></div>
              <div><strong>₹0</strong><span>Shipping over ₹999</span></div>
            </div>
          </div>

          <div className="hero-art" aria-label="Black Friday sale illustration">
            <div className="art-topline"><span>THE EDIT / 001</span><span>WINTER SALE</span></div>
            <div className="art-circle circle-one" />
            <div className="art-circle circle-two" />
            <div className="art-sun" />
            <div className="art-product art-headphones">◉</div>
            <div className="art-product art-bag">B.</div>
            <div className="art-product art-watch">◷</div>
            <div className="art-sticker"><span>BLACK</span><strong>FRIDAY</strong><small>GOOD FINDS ONLY</small></div>
            <div className="art-bottomline"><span>EST. FOR GOOD FINDS</span><span>2026 © BF STUDIO</span></div>
          </div>
        </section>

        <section className="benefits">
          <div><span>↗</span><p><strong>Great finds</strong><small>Thoughtfully selected</small></p></div>
          <div><span>◇</span><p><strong>Prices you'll love</strong><small>Up to 50% off</small></p></div>
          <div><span>□</span><p><strong>Easy checkout</strong><small>Simple and secure demo</small></p></div>
          <div><span>↺</span><p><strong>Made for everyone</strong><small>Everyday essentials</small></p></div>
        </section>

        <section className="products-section" id="products">
          <div className="section-heading">
            <div>
              <div className="eyebrow">THE BLACK FRIDAY EDIT</div>
              <h2>Worth a closer look<span>.</span></h2>
              <p>Good design, everyday favourites, very good prices.</p>
            </div>
            <div className="product-total">{filteredProducts.length} PRODUCTS</div>
          </div>

          <div className="shop-controls">
            <div className="category-tabs">
              {['All', 'Electronics', 'Fashion', 'Home'].map(item => (
                <button
                  key={item}
                  className={category === item ? 'category-tab active' : 'category-tab'}
                  onClick={() => setCategory(item)}
                >
                  {item}
                </button>
              ))}
            </div>
            <div className="shop-tools">
              <input
                className="search-input"
                aria-label="Search products"
                placeholder="Search the edit..."
                value={search}
                onChange={event => setSearch(event.target.value)}
              />
              <select aria-label="Sort products" value={sort} onChange={event => setSort(event.target.value)}>
                <option value="featured">Featured</option>
                <option value="low">Price: low to high</option>
                <option value="high">Price: high to low</option>
                <option value="rating">Top rated</option>
              </select>
            </div>
          </div>

          {catalogStatus === 'loading' && <p className="empty-state" role="status">Loading the sale…</p>}
          {catalogStatus === 'error' && (
            <div className="empty-state catalog-error" role="alert">
              <p>We couldn't load products. {catalogError}</p>
              <button className="primary-button" onClick={retryCatalog}>Try again ↻</button>
            </div>
          )}

          <div className="product-grid">
            {catalogStatus === 'ready' && filteredProducts.map(product => (
              <article className="product-card" key={product.id}>
                <div className="product-image" style={{ background: product.color }}>
                  <span className="product-tag">{product.tag}</span>
                  <span className="product-emoji" aria-hidden="true">{symbols[product.icon]}</span>
                  <span className="image-index">BF / 0{product.id}</span>
                </div>
                <div className="product-info">
                  <div className="product-meta"><span>{product.category}</span><span>★ {product.rating}</span></div>
                  <h3>{product.name}</h3>
                  <div className="product-buy">
                    <div><strong>{money(product.price)}</strong><del>{money(product.oldPrice)}</del></div>
                    <button className="add-button" onClick={() => addToCart(product)} aria-label={`Add ${product.name} to bag`}>+</button>
                  </div>
                </div>
              </article>
            ))}
          </div>
          {catalogStatus === 'ready' && filteredProducts.length === 0 && (
            <p className="empty-state">
              {products.length === 0 ? 'No products are available right now.' : 'No products found. Try another search.'}
            </p>
          )}
        </section>

        <section className="sale-banner" id="story">
          <div>
            <div className="eyebrow">A LITTLE EXTRA FOR YOU</div>
            <h2>Your first order.<br /><em>A little less.</em></h2>
            <p>Use the code below at checkout for an extra 10% off your demo order.</p>
          </div>
          <button className="coupon-badge" onClick={() => {
            setCoupon('BLACK10')
            setMessage('BLACK10 copied into your coupon field. Apply it in your bag.')
            document.getElementById('cart')?.scrollIntoView({ behavior: 'smooth' })
          }}>
            <span>YOUR CODE</span><strong>BLACK10</strong><small>CLICK TO USE ↗</small>
          </button>
        </section>

        <section className="cart-section" id="cart">
          <div className="section-heading">
            <div><div className="eyebrow">YOUR PICKS</div><h2>Your shopping bag<span>.</span></h2></div>
            <div className="product-total">{cartCount} ITEMS</div>
          </div>

          {cartProducts.length === 0 ? (
            <div className="empty-cart"><span>＋</span><h3>Your bag is taking a little break.</h3><p>Find something you love and add it here.</p><a className="primary-button" href="#products">Explore the sale ↗</a></div>
          ) : (
            <div className="cart-layout">
              <div className="cart-items">
                {cartProducts.map(product => (
                  <div className="cart-item" key={product.id}>
                    <div className="cart-item-icon" style={{ background: product.color }}>{symbols[product.icon]}</div>
                    <div className="cart-item-info"><strong>{product.name}</strong><span>{money(product.price)} each</span></div>
                    <div className="quantity-control">
                      <button onClick={() => changeQuantity(product.id, -1)} aria-label="Decrease quantity">−</button>
                      <span>{cart[product.id]}</span>
                      <button onClick={() => changeQuantity(product.id, 1)} aria-label="Increase quantity">+</button>
                    </div>
                    <strong>{money(product.price * cart[product.id])}</strong>
                  </div>
                ))}
              </div>
              <div className="order-summary">
                <h3>Order summary</h3>
                <div className="coupon-entry"><input aria-label="Coupon code" placeholder="Coupon code" value={coupon} onChange={event => setCoupon(event.target.value)} /><button onClick={applyCoupon}>Apply</button></div>
                <div className="summary-line"><span>Subtotal</span><span>{money(subtotal)}</span></div>
                <div className="summary-line"><span>Shipping</span><span>{subtotal >= 999 ? 'FREE' : subtotal === 0 ? '—' : money(79)}</span></div>
                {appliedCoupon && <div className="summary-line discount-line"><span>BLACK10 discount</span><span>−{money(discount)}</span></div>}
                <div className="summary-total"><span>Total</span><strong>{money(total + (subtotal > 0 && subtotal < 999 ? 79 : 0))}</strong></div>
                <button className="primary-button checkout-button" onClick={() => { setCheckout(true); setMessage('') }}>Continue to checkout ↗</button>
                <small className="demo-note">Demo checkout only. No real payment is collected.</small>
              </div>
            </div>
          )}

          {message && <p className="status-message" role="status">{message}</p>}

          {checkout && (
            <form className="checkout-form" onSubmit={placeOrder}>
              <div className="eyebrow">DEMO CHECKOUT</div>
              <h3>Almost yours.</h3>
              <p>Enter a name to simulate placing your order. No payment details are needed.</p>
              <label htmlFor="customer-name">Your name</label>
              <input id="customer-name" required maxLength={60} value={customerName} onChange={event => setCustomerName(event.target.value)} placeholder="Enter your name" />
              {orderError && <p className="order-error" role="alert">{orderError}</p>}
              <button className="primary-button" type="submit" disabled={submitting}>{submitting ? 'Placing order…' : 'Place demo order ↗'}</button>
              <button className="cancel-button" type="button" onClick={() => { setCheckout(false); setOrderError('') }}>Cancel</button>
            </form>
          )}

          {orderPlaced && (
            <div className="order-success" role="status">
              <span>✓</span><div><div className="eyebrow">ORDER CONFIRMED</div><h3>Thank you, {customerName}!</h3><p>Your demo order number is <strong>{orderNumber}</strong>{orderTotal !== null && <> for <strong>{money(orderTotal)}</strong></>}. No real payment was made and the order is not stored.</p></div>
            </div>
          )}
        </section>
      </main>

      <footer className="footer">
        <a className="brand footer-brand" href="#home"><span className="brand-mark">B.</span><span>black<span className="brand-light">friday</span></span></a>
        <p>Good things, better prices. Made for the everyday.</p>
        {/* Live deployment info from GET /api/version — proves which release and environment served this page. */}
        <span className={`footer-status deploy-${deploymentStatus === 'ready' ? deployment.color : deploymentStatus}`} data-testid="deployment-info">
          <span className="live-dot" />{' '}
          {deploymentStatus === 'loading' && 'CHECKING VERSION…'}
          {deploymentStatus === 'error' && 'VERSION UNAVAILABLE'}
          {deploymentStatus === 'ready' && `${deployment.color.toUpperCase()} · V${deployment.version}`}
        </span>
        <small>© 2026 Black Friday Studio. Student DevOps project demo.</small>
      </footer>
    </div>
  )
}

export default App
