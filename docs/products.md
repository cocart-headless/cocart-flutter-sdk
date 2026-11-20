# Products API

The Products API is public and requires no authentication. Access it via `client.products()`.

## List Products

```dart
// All products
final response = await client.products().all();

// With parameters
final response = await client.products().all({
  'per_page': '12',
  'page': '2',
  'orderby': 'popularity',
});

// The list is under `products`, with the page count alongside
final products = response.get('products') as List? ?? [];
final totalPages = response.get('total_pages');
```

Product responses carry a lot for headless pages (related products, embedded variations with price and stock, upsells, cross-sells, stock, extension meta). For a listing that needs less, ask for just those fields; CoCart then skips building the rest:

```dart
final response = await client.products().all({
  'per_page': '20',
  '_fields': 'id,name,slug,prices,images,add_to_cart',
});
```

Prices are minor-unit strings under `prices` (`'1800'` for 18.00; see `CurrencyFormatter` in [Utilities](utilities.md)), image `src` is a map of sizes (`thumbnail`, `medium`, `full`…), and `attributes` is keyed by attribute (`attribute_pa_color`).

## Parameters Reference

| Parameter | Type | Description |
|---|---|---|
| `page` | `String` | Page number (default: `'1'`) |
| `per_page` | `String` | Items per page (default: `'10'`, max: `'100'`) |
| `search` | `String` | Search term |
| `category` | `String` | Filter by category slug |
| `tag` | `String` | Filter by tag slug |
| `brand` | `String` | Filter by brand slug (CoCart Starter) |
| `featured` | `String` | Filter featured products (`'true'` / `'false'`) |
| `on_sale` | `String` | Filter on-sale products (`'true'` / `'false'`) |
| `min_price` | `String` | Minimum price |
| `max_price` | `String` | Maximum price |
| `stock_status` | `String` | `'instock'`, `'outofstock'`, `'onbackorder'` |
| `orderby` | `String` | Sort order: `date`, `id`, `menu_order`, `include`, `title`, `slug`, `name`, `alphabetical`, `reverse_alpha`, `popularity`, `sales`, `rating`, `review_count`, `by_stock`, `on_sale_first`, `featured_first`, `price_asc`, `price_desc`; `relevance` and `rand` need CoCart Starter. Sort by price with `price_asc` or `price_desc`: CoCart rejects `price` |
| `order` | `String` | Sort direction (`'asc'` or `'desc'`) |
| `_fields` | `String` | Comma-separated fields to return |

## Filtering Shortcuts

Each shortcut adds its filter to any others you pass:

```dart
await client.products().search('wireless headphones');
await client.products().byCategory('clothing', {'per_page': '20'});
await client.products().byTag('summer');
await client.products().byBrand('nike'); // CoCart Starter
await client.products().featured({'per_page': '4'});
await client.products().onSale();
await client.products().byPriceRange(minPrice: '10', maxPrice: '50');
await client.products().byStockStatus(StockStatus.inStock);
await client.products().paginate(2, 12);

// Cheapest first (CoCart rejects plain 'price': use priceAsc or priceDesc)
await client.products().sortBy(ProductOrderBy.priceAsc);
await client.products().sortBy(ProductOrderBy.popularity, SortOrder.desc);
```

`ProductOrderBy`, `SortOrder` and `StockStatus` hold the values CoCart accepts; `.value` gives the string sent.

## Single Product

### By ID or SKU

`find()` accepts either the numeric product/variation ID or the product's SKU — either one works the same way.

```dart
final product = await client.products().find(42);

// Or by SKU
final product = await client.products().find('PCT-2024');

print(product.get('name'));
print(product.get('prices.price')); // minor units, e.g. '1800'
```

### By Slug

> CoCart Starter only — throws `VersionError` in legacy mode.

```dart
final product = await client.products().findBySlug('blue-t-shirt');
```

## Variations

Variable products have variations (e.g. different sizes or colors). Each has its own price, stock and SKU.

```dart
// All variations
final variations = await client.products().variations(42);

// A specific variation (CoCart Starter)
final variation = await client.products().variation(42, 101);
```

## Categories and Tags

```dart
final categories = await client.products().categories({'per_page': '50'});
final category = await client.products().category(20); // by ID (CoCart Starter)

final tags = await client.products().tags();
final tag = await client.products().tag(8); // by ID (CoCart Starter)
```

To list the products in a category or with a tag, use `byCategory()` or `byTag()` with its slug (see [Filtering Shortcuts](#filtering-shortcuts)).

Categories, tags, attributes, attribute terms, reviews and variations come back as a list: read it with `toList()`, or with an index in `get()`:

```dart
final categories = await client.products().categories();
categories.toList().length;
categories.get('0.name'); // 'Accessories'
```

## Attributes

Attributes define variable product options (e.g. Color, Size). Each attribute has **terms**, its values ("Red", "Blue"…).

```dart
// All attributes, and one by ID
final attrs = await client.products().attributes();
final attr = await client.products().attribute(1);

// An attribute's terms (e.g. every color), and one term
final terms = await client.products().attributeTerms(1);
final term = await client.products().attributeTerm(1, 5);

// The same by slug (CoCart Starter)
final color = await client.products().attributeBySlug('color');
final colors = await client.products().attributeTermsBySlug('color');
final blue = await client.products().attributeTermBySlug('color', 'blue');
```

## Brands

> CoCart Starter only.

```dart
final brands = await client.products().brands();
final brand = await client.products().brand(5); // by ID
final products = await client.products().byBrand('nike'); // products by brand slug
```

## Reviews

```dart
// All reviews
final reviews = await client.products().reviews();

// One product's reviews
final productReviews = await client.products().productReviews(42);

// The authenticated customer's reviews (CoCart Starter)
final mine = await client.products().myReviews();

// Post a review
await client.products().createReview({
  'product_id': 42,
  'review': 'Warm and well made.',
  'rating': 5,
  'reviewer': 'Jane', // guests
  'reviewer_email': 'jane@example.com',
});
```

## Shipping Rates for a Product

> Requires the **CoCart Plus** plugin.

Shipping rates for a product before it's added to the cart, priced for the store's (or the customer's) location. Pass a variation ID, or the parent with the variation's attributes:

```dart
final rates = await client.products().shippingRates(154, quantity: 2);
final rates = await client.products().shippingRates(134, variation: {
  'attribute_pa_color': 'blue',
  'attribute_logo': 'Yes',
});

final packages = rates.get('packages') as Map? ?? {};
for (final package in packages.values) {
  for (final rate in (package['rates'] as Map? ?? {}).values) {
    print('${rate['label']}: ${rate['cost']}'); // cost in minor units
  }
}
```

The request is sent without the cart key: the route prices a simulated cart and refuses one with `400 cocart_calculate_product_shipping_rates_cart_access_denied`. External and grouped products can't be priced (also `400`).

## SEO Data

> Requires the **CoCart SEO Pack** plugin.

```dart
final seo = await client.products().seo(42);
final seo = await client.products().seoBySlug('blue-t-shirt');

print(seo.get('meta_data.meta_title'));
```

## Working with Responses

```dart
final product = await client.products().find(42);

// Dot-notation access
print(product.get('name'));
print(product.get('prices.price'));
print(product.get('categories.0.name'));

// Serialize
final data = product.toObject();
final json = product.toJson();
```

See [Error Handling](error-handling.md) for handling API errors.
