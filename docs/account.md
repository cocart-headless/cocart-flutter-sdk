# Account API

> [!IMPORTANT]
> The Account API is supported by this SDK, but not yet available in a released version of the CoCart plugin. This documentation is ready for when it ships.

Registration, profile, password, address, order history, downloads, reviews and subscriptions. All methods require the customer to be authenticated with Basic Auth or JWT, except `register()`, the guest order lookups and `requestOrderWithdrawal()`. Access it via `client.account()`.

> **Note:** All account routes call `cocart/v2/my-account/...` directly, bypassing the configurable namespace and REST prefix. This is by design — the Account API always lives at that fixed path.

Each document the account routes return (the customer, an order, a subscription) has `object` (`customer`, `order`, `subscription`). An order or subscription also has `allowed_actions`, the names of what the customer may do with it now (e.g. `pay`, `cancel`). A change also returns `result` with what it did (`{code, message}`, e.g. `account_updated` or `account_created`).

`getProfile()`, `getOrder()`, `getGuestOrder()` and `getSubscription()` take `formatted: true` for prices formatted for display, and `metaKeys` for the meta keys to include: `getOrder(123, formatted: true, metaKeys: ['gift_message'])`.

## Register

> Requires the **CoCart Plus** plugin.

Registers a new customer account. It doesn't need the customer to be logged in: it's the entry point before authentication.

```dart
final response = await client.account().register(
  'jane@example.com',
  username: 'jane', // optional if the store generates usernames from the email
  password: 'a-strong-password', // optional if the store generates passwords
);

response.statusCode;         // 201
response.get('object');      // 'customer'
response.get('result.code'); // 'account_created'
response.get('id');          // 42
```

It doesn't log the customer in: log in next (Basic Auth or `jwt().login()`).

The username and password are sent as `requested_username` and `requested_password`, not `username` and `password`: CoCart treats a request with non-empty `username`/`password` fields as a Basic Auth attempt, which would reject the registration.

| Status | Code | Meaning |
|---|---|---|
| `400` | `cocart_invalid_email` | Email missing or invalid |
| `400` | `cocart_registration_invalid_username`, `cocart_registration_reserved_username` | The requested username can't be used (e.g. `admin`, `root`) |
| `400` | `cocart_registration_missing_password`, `cocart_registration_weak_password` | The store needs a password, or a stronger one |
| `400` | `cocart_account_creation_failed` | The account couldn't be created |
| `409` | `cocart_account_exists` | Email is already registered |
| `409` | `cocart_registration_username_exists` | Username is already taken |

## Profile

```dart
final profile = await client.account().getProfile();
print(profile.get('display_name'));
print(profile.get('email'));
print(profile.get('billing.city'));

// Update profile fields: send only what changes
final updated = await client.account().updateProfile({
  'account_first_name': 'John',
  'account_display_name': 'John Doe',
});
updated.get('result.code'); // 'account_updated'
```

Every field at fault is reported at once in the error's `fields` (`{path: message}`), with the first in `field`.

### Change Password

You pass readable names and the SDK sends WooCommerce's field names (`password_current`, `password_1`, `password_2`):

```dart
await client.account().changePassword(
  current: 'old-password',
  password: 'new-password',
  confirm: 'new-password',
);
```

It sends only the three password fields, in one request, and returns the customer with `account_updated` in `result`. A wrong current password is `cocart_account_incorrect_current_password`.

### Update Address

Saves the customer's billing and/or shipping address. Fields are unprefixed:

```dart
final address = {
  'first_name': 'Jane',
  'address_1': '1 Main St',
  'city': 'Paris',
  'postcode': '75001',
  'country': 'FR',
};
await client.account().updateAddress({
  'billing_address': address,
  'shipping_address': address,
});
```

## Orders

```dart
// List orders, newest first: {orders, pagination}
final orders = await client.account().getOrders({'page': 1, 'per_page': 10});
orders.get('pagination');
orders.getHeader('X-WP-Total');      // the number of orders
orders.getHeader('X-WP-TotalPages');

// Filter them
final recent = await client.account().getOrders({
  'status': ['processing', 'completed'], // one status, or a list
  'after': '2026-01-01T00:00:00',        // ISO 8601
  'before': '2026-12-31T23:59:59',
  'subscription_order_type': 'renewal',  // parent, renewal, switch or resubscribe
  'formatted': true,
  'meta_keys': ['gift_message'],
});

// Get a single order
final order = await client.account().getOrder(123);
order.get('status.code'); // 'processing'

// Get a guest order (by ID and billing email) — no authentication required.
// It comes without its key. Lookups are rate limited (429 cocart_guest_lookup_rate_limited).
final guestOrder = await client.account().getGuestOrder(123, 'guest@example.com');

// Cancel an order where WooCommerce allows it (for example a pending or failed order)
final cancelled = await client.account().cancelOrder(123);
cancelled.get('status.code'); // 'cancelled'
```

`getOrders()` takes `page`, `per_page`, `order`, `status`, `after`, `before`, `subscription_order_type`, `formatted` and `meta_keys`. A list is sent comma-joined. Someone else's order is `404 cocart_order_not_found`.

## Downloads

Each answers with the list of downloads itself: read it with `toList()`.

```dart
// The files one order can download (GET my-account/orders/{id}/downloads)
final downloads = await client.account().getOrderDownloads(123);

// For a guest order, with its billing email
final guestDownloads =
    await client.account().getGuestOrderDownloads(123, 'guest@example.com');

for (final download in downloads.toList()) {
  print(download);
}

// All downloads available to the authenticated user
final allDownloads = await client.account().getDownloads();
```

## Reviews

The product reviews written by the authenticated customer (`GET products/reviews/mine`, the same as `products().myReviews()`):

```dart
final reviews = await client.account().getReviews();
```

## Email Verification

> Requires the **CoCart Plus** plugin.

```dart
// Confirm a pending email change, with the key and user ID from the emailed link.
await client.account().verifyEmail(key, userId);

// Prove ownership of the account email so WooCommerce links past guest orders to it (WooCommerce 11+).
final sent = await client.account().sendOrderEmailVerification();
sent.get('status'); // 'sent' or 'throttled' (once a minute)
await client.account().verifyOrderEmail(key, userId);
```

## Subscriptions

> Requires the **CoCart Plus** plugin and WooCommerce Subscriptions.

```dart
final list = await client.account().getSubscriptions({
  'page': 1,
  'per_page': 10,
  'status': ['active', 'on-hold'], // one status, or a list
});
final one = await client.account().getSubscription(512);
final asGuest = await client.account().getSubscription(512, email: 'guest@example.com');

await client.account().suspendSubscription(512);
await client.account().reactivateSubscription(512);
await client.account().cancelSubscription(512);
await client.account().setSubscriptionAutoRenew(512, false);

// Resubscribe puts the ended subscription's items in the cart; check out as usual, or undo it.
await client.account().resubscribe(512);
await client.account().cancelResubscribe(512);
```

## Changing a Subscription's Payment Method

> Requires WooCommerce Subscriptions. The customer must be logged in.

A subscription can switch to a payment method the customer has saved, or to a new card. Use a gateway that can charge renewals (`supportsSubscriptions` on a saved method, `supports.subscriptions` in `getPaymentMethods()`).

`updateSubscriptionPaymentMethod()` can take payment like checkout, so it returns the same [`CheckoutResult`](checkout.md#reading-the-result), read from the subscription sent back: `object` is `subscription`, `subscriptionId` its ID, and `code` is `payment_method_changed` once changed. A new card may need 3D Secure.

**With a saved card:**

```dart
final saved = (await client.checkout().getSavedPaymentMethods())
    .where((method) => method.supportsSubscriptions)
    .toList();
final method = saved.first; // the one the customer picks, e.g. 'Visa ending in 4242' (method.label)

final result = await client.account().updateSubscriptionPaymentMethod(512, {
  'payment_method': method.gatewayId,
  'token_id': method.id,
});
```

**With a new card**, create a payment method as in the [Quick Start](checkout.md#quick-start):

```dart
final result = await client.account().updateSubscriptionPaymentMethod(512, {
  'payment_method': 'stripe',
  'payment_data': {'wc-stripe-payment-method': paymentMethod.id},
});
```

The new card is saved to the customer's account, since the renewals charge it.

**Reading the result:**

```dart
if (result.isComplete) {
  result.message;                         // 'Your subscription will now be paid with Visa ending in 4242.'
  result.response.get('payment.title');   // 'Visa ending in 4242'
} else if (result.needsConfirmation) {
  await confirmCard(result); // then call updateSubscriptionPaymentMethod() again with the same input
} else if (result.needsRedirect) {
  await openOffSite(result.redirectUrl!);
} else {
  showError(result.message);
}
```

Confirm as in [3D Secure in the App](checkout.md#3d-secure-in-the-app); a new card usually gives a SetupIntent (`result.intentType` is `'setup_intent'`). After an off-site step, `getSubscription(512)` shows the new method.

| Code | HTTP | Meaning |
|---|---|---|
| `cocart_subscription_not_found` | 404 | No such subscription for this customer |
| `cocart_subscription_payment_method_change_unsupported` | 400 | The gateway can't change the subscription's payment method |
| `cocart_subscription_payment_token_required` | 400 | Pass a saved method's `token_id`, or a new card in `payment_data` |
| `cocart_invalid_payment_method` | 400 | The saved method isn't the customer's, or no longer exists |
| `cocart_subscription_payment_token_needs_confirmation` | 400 | The saved method must be confirmed before it can pay renewals |
| `cocart_subscription_cannot_change_payment_method` | 409 | The subscription's payment method can't be changed now |
| `cocart_payment_in_progress` | 409 | Another change is still running for it |

A declined card isn't an error: it comes back as a failed result, as at checkout.

## Saved Payment Methods

> Requires CoCart Plus. The customer must be logged in.

The payment methods the customer has saved, for every gateway, managed without placing an order. `getPaymentMethods()` returns them as a list, empty when there are none:

```dart
final methods = await client.account().getPaymentMethods();
for (final method in methods.toList().cast<Map<String, dynamic>>()) {
  method['id'];                   // 42
  method['payment_method'];       // 'stripe'
  method['payment_method_title']; // 'Credit card'
  method['label'];                // 'Visa ending in 4242 (expires 12/30)'
  method['expires'];              // '12/2030', or null
  method['is_default'];
  method['allowed_actions'];      // ['set_default', 'delete']: what the customer can do with it now
}

await client.account().setDefaultPaymentMethod(42); // result.code 'default_payment_method_set'
await client.account().deletePaymentMethod(42);     // result.code 'payment_method_deleted'
```

The last two return the payment method, with what happened in `result`. Show the customer its `message`: when a subscription moves to another payment method, it says so.

### Add a Payment Method

Only offer it for gateways with `supports.add_payment_method` in the checkout's [payment methods](checkout.md#saved-payment-methods); it is always `false` for a guest. Send the same `payment_data` as at checkout, from the [Quick Start](checkout.md#quick-start) (nothing is charged). A card may need 3D Secure, so `addPaymentMethod()` returns the same [`CheckoutResult`](checkout.md#reading-the-result) as checkout:

```dart
final result = await client.account().addPaymentMethod({
  'payment_method': 'stripe',
  'payment_data': {'wc-stripe-payment-method': paymentMethod.id},
  'is_default': true, // optional
});

if (result.isComplete) {
  result.code;                  // 'payment_method_added'
  result.paymentMethodId;       // 42
  result.response.get('label'); // 'Visa ending in 4242 (expires 12/30)'
} else if (result.needsConfirmation) {
  await confirmCard(result); // then call addPaymentMethod() again with the same input
} else if (result.needsRedirect) {
  await openOffSite(result.redirectUrl!); // then call addPaymentMethod() again with the same input
} else if (result.isPending) {
  // Not confirmed yet: getPaymentMethods() shows it once it is.
} else {
  showError(result.message);
}
```

Confirm as in [3D Secure in the App](checkout.md#3d-secure-in-the-app). The customer's first payment method is always their default, and some gateways make every new one the default: `is_default` in the response says.

| Code | HTTP | Meaning |
|---|---|---|
| `cocart_invalid_payment_method` | 400 | The gateway isn't available |
| `cocart_add_payment_method_unsupported` | 400 | The gateway only saves payment methods at checkout, if at all |
| `cocart_payment_method_not_found` | 404 | No such saved payment method for this customer |
| `cocart_payment_method_cannot_be_deleted` | 409 | It is in use, e.g. by a subscription |
| `cocart_payment_in_progress` | 409 | Another one is still being added |
| `cocart_rate_limit_exceeded` | 429 | Less than 20 seconds since the last one; `data.retry_after` in the response gives the seconds to wait. Sending the same request again after 3D Secure doesn't count |

A declined card isn't an error: it comes back as a failed result, as at checkout.

## Order Withdrawal

> Requires the **CoCart Plus** plugin.

Submits a right-of-withdrawal request (WooCommerce's order withdrawal feature). No login needed; the response is the same whether or not the order matched:

```dart
await client.account().requestOrderWithdrawal({
  'first_name': 'Jane',
  'last_name': 'Doe',
  'email': 'jane@example.com',
  'email_confirmation': 'jane@example.com',
  'order_number': '1042',
  'withdrawal_type': 'full_order', // or 'specific_items_only' with additional_details
});
```

## Error Handling

If the CoCart plugin is not installed or the account endpoint is unreachable, the SDK catches `rest_no_route` errors and rethrows them with a clearer code:

```dart
try {
  await client.account().getProfile();
} on CoCartException catch (e) {
  if (e.errorCode == 'cocart_plugin_required') {
    // The CoCart plugin is not active on the store
  }
}
```
