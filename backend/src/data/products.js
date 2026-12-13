// Product catalogue. Kept in code because the demo catalogue is small and fixed;
// see docs for why no database is used at this stage.
export const products = Object.freeze([
  { id: 1, name: 'Studio Wireless Headphones', category: 'Electronics', price: 2499, oldPrice: 3999, rating: 4.8, tag: 'BESTSELLER', icon: 'headphones', color: '#e8dfd4' },
  { id: 2, name: 'Everyday Classic Sneakers', category: 'Fashion', price: 1899, oldPrice: 2999, rating: 4.6, tag: 'HOT DEAL', icon: 'sneakers', color: '#e5e8df' },
  { id: 3, name: 'Minimal Ceramic Table Lamp', category: 'Home', price: 1299, oldPrice: 2199, rating: 4.7, tag: 'LIMITED', icon: 'lamp', color: '#e9e1d7' },
  { id: 4, name: 'Smart Watch Series One', category: 'Electronics', price: 3299, oldPrice: 4999, rating: 4.5, tag: 'TOP PICK', icon: 'watch', color: '#dce5e5' },
  { id: 5, name: 'Everyday Carry Backpack', category: 'Fashion', price: 1599, oldPrice: 2499, rating: 4.6, tag: 'BESTSELLER', icon: 'bag', color: '#e5dfd7' },
  { id: 6, name: 'Pour-Over Coffee Set', category: 'Home', price: 999, oldPrice: 1599, rating: 4.9, tag: 'STAFF PICK', icon: 'coffee', color: '#e8dfd5' },
  { id: 7, name: 'Portable Bluetooth Speaker', category: 'Electronics', price: 1799, oldPrice: 2799, rating: 4.4, tag: 'HOT DEAL', icon: 'speaker', color: '#dfe4ed' },
  { id: 8, name: 'Essential Everyday Jacket', category: 'Fashion', price: 2199, oldPrice: 3499, rating: 4.7, tag: 'LIMITED', icon: 'jacket', color: '#e5e1d9' },
].map(Object.freeze))

export function findProduct(id) {
  return products.find(product => product.id === id)
}
