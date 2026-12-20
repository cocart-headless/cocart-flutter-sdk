# Error Handling

All SDK methods can throw exceptions. Use `try`/`catch` to handle them:

```dart
try {
  await client.cart().addItem(123, 1);
} on CoCartException catch (e) {
  print('Error: ${e.message}');
  print('Status: ${e.statusCode}');
  print('Data: ${e.data}');
}
```

## Error Hierarchy

```
CoCartException (base)
├── AuthException
│   └── TwoFactorAuthRequiredException
├── NetworkException
├── RateLimitException
└── VersionError

ValidationError (separate — thrown before any HTTP request)
```

## Catching Errors

Use Dart's typed `on` clauses to handle specific error types:

```dart
try {
  await client.cart().addItem(123, 1);
} on ValidationError catch (e) {
  // Client-side validation failed — no network request was made
  print('Validation: ${e.message}');
} on AuthException catch (e) {
  // Authentication failed (401, 403)
  print('Auth: ${e.message}');
} on RateLimitException catch (e) {
  // Too many requests (429)
  print('Rate limited. Retry after: ${e.retryAfter}');
} on NetworkException catch (e) {
  // Network failure (timeout, connection error)
  print('Network: ${e.message}');
} on CoCartException catch (e) {
  // Any other API error (400, 404, 500, etc.)
  print('API error: ${e.message} (${e.statusCode})');
}
```

## Error Properties

### CoCartException

| Property | Type | Description |
|---|---|---|
| `message` | `String` | Human-readable error message |
| `statusCode` | `int?` | HTTP status code (if from a response) |
| `data` | `Map<String, dynamic>?` | Full response body for inspection |
| `errorCode` | `String?` | The API error code (`data['code']`), e.g. `'cocart_not_enough_in_stock'` |
| `fields` | `Map<String, String>` | Every field at fault, by path, with its message (`data.fields`), e.g. `{'billing.postcode': 'Enter a valid postcode.'}`. Empty when the error isn't about fields |
| `field` | `String?` | The first field at fault (`data.field`), e.g. `'billing.postcode'` |
| `reason` | `String?` | The underlying plugin's own reason, when there is one (`data.reason`) |

CoCart Plus checks a whole form at once, so show each of `fields` next to its input:

```dart
try {
  await client.checkout().update({'billing_address': address});
} on CoCartException catch (e) {
  e.fields.forEach((path, message) => showFieldError(path, message));
}
```

`getCart()` returns the cart sent with an error, or `null`. Since CoCart Starter 5, `cocart_item_not_in_cart` carries the current cart, so you can refresh the page without another request:

```dart
try {
  await client.cart().updateItem('item_key_abc', 2);
} on CoCartException catch (e) {
  if (e.errorCode == 'cocart_item_not_in_cart') {
    final cart = e.getCart(); // the cart as it is now
  }
}
```

### RateLimitException

Extends `CoCartException` with:

| Property | Type | Description |
|---|---|---|
| `retryAfter` | `Duration?` | How long to wait before retrying |

### ValidationError

| Property | Type | Description |
|---|---|---|
| `message` | `String` | What validation rule was violated |

## HTTP Status Code Mapping

| HTTP Status | Error Thrown | Typical Causes |
|---|---|---|
| 400 | `CoCartException` | Invalid input, out of stock, a field at fault (`fields`) |
| 401 | `AuthException` | Missing or invalid credentials |
| 401 (`cocart_2fa_required`) | `TwoFactorAuthRequiredException` | JWT login needs a two-factor code |
| 403 | `AuthException` | Expired token, insufficient permissions |
| 404 | `CoCartException` | Endpoint not found, product not found |
| 409 | `CoCartException` | A refused state, whatever its code says: `cocart_order_invalid_status`, `cocart_payment_in_progress`, `cocart_checkout_total_mismatch` |
| 429 | `RateLimitException` | Too many requests. `retryAfter` comes from `RateLimit-Retry-After` (what CoCart Plus sends), else `Retry-After`, else `data.retry_after` in the response |
| 5xx | `CoCartException` | Server error |
| Network failure | `NetworkException` | Timeout, no connection |

## Client-Side Validation Errors

The SDK validates input **before** making any network request. These throw `ValidationError` immediately, with no HTTP call:

```dart
// Product ID must be positive
try {
  await client.cart().addItem(-1, 1);
} on ValidationError catch (e) {
  print(e); // "ValidationError: Product ID must be a positive integer"
}

// Quantity must be positive
try {
  await client.cart().addItem(42, 0);
} on ValidationError catch (e) {
  print(e); // "ValidationError: Quantity must be a positive number"
}
```

### Standalone Validators

```dart
validateProductId(42);            // OK — no exception
validateQuantity(2);              // OK
validateEmail('user@test.com');   // OK

validateProductId(-1);            // throws ValidationError
validateQuantity(0);              // throws ValidationError
validateEmail('not-an-email');    // throws ValidationError
```

## JWT Token Expiry

Check token expiry proactively instead of waiting for a 401:

```dart
if (client.jwt().isTokenExpired()) {
  await client.jwt().refresh();
}

// Or use withAutoRefresh to handle it automatically
final cart = await client.jwt().withAutoRefresh(() async {
  return client.cart().get();
});
```

## Legacy Plugin Version Guard

Methods that require CoCart Starter throw `VersionError` in legacy mode:

```dart
final client = CoCart('https://your-store.com',
    CoCartOptions(mainPlugin: 'legacy'));

try {
  await client.products().findBySlug('my-product');
} on VersionError catch (e) {
  print(e); // "VersionError: findBySlug requires CoCart Starter..."
}
```

## Common Error Scenarios

### Product Not Found

```dart
try {
  await client.products().find(99999);
} on CoCartException catch (e) {
  print(e.statusCode); // 404
  print(e.errorCode); // 'cocart_product_not_found'
}
```

### Out of Stock

```dart
try {
  await client.cart().addItem(42, 100);
} on CoCartException catch (e) {
  print(e.statusCode); // 400
  print(e.errorCode); // 'cocart_not_enough_in_stock'
}
```

### Expired Guest Cart

CoCart Starter 5 refuses a guest cart key whose cart no longer exists (`404 cocart_invalid_cart`), for example after it expired. You don't need to handle it: the client forgets the stored cart key and retries the request once as a new guest. A logged-in customer's request isn't retried, and the error is thrown if the retry fails too.

### Network / Timeout Errors

```dart
final client = CoCart('https://your-store.com')
    .setTimeout(5000); // 5 second timeout

try {
  await client.cart().get();
} on NetworkException catch (e) {
  print('Network error: ${e.message}');
}
```

Error messages never include the URL's query string, so a guest's cart key or an order key doesn't end up in your logs or crash reports. The CoCart Plus routes (checkout, account, order-received…) name the method and route: `GET /cocart/v2/order-received/12: Not found. [cocart_order_not_found]`.
