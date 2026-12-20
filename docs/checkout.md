# Checkout

> Requires **CoCart Plus 2.0** and at least one WooCommerce payment gateway.

Checkout turns the customer's cart into an order and takes payment. **The card never passes through the CoCart SDK**:
- The gateway's own Flutter plugin (for Stripe, `flutter_stripe` with your publishable key) collects the card and sends it straight to the gateway.
- Your app gets back a payment method ID, and places the order with it.

- [How It Works](#how-it-works)
- [Quick Start](#quick-start)
- [Showing the Checkout](#showing-the-checkout)
- [Placing the Order](#placing-the-order)
- [Reading the Result](#reading-the-result)
- [3D Secure in the App](#3d-secure-in-the-app)
- [Paid Outside the Checkout](#paid-outside-the-checkout)
- [Off-Site Steps](#off-site-steps)
- [Saved Payment Methods](#saved-payment-methods)
- [The Thank-You Screen](#the-thank-you-screen)
- [Paying for an Unpaid Order](#paying-for-an-unpaid-order)
- [Address Autocomplete](#address-autocomplete)
- [Errors Before Payment](#errors-before-payment)
- [When No Answer Comes Back](#when-no-answer-comes-back)
- [Changing a Subscription's Payment Method](#changing-a-subscriptions-payment-method)

## How It Works

1. **Show the review screen** with `get()`: it snapshots the total the customer sees. Call it when the screen opens, not just before placing the order.
2. **Save what the customer enters** with `update()`, and show what wasn't applied (`result.not_applied`).
3. **The gateway's plugin turns the card into a payment method ID.**
4. **`placeOrder()`** creates the order and takes payment.
5. **Act on the result:**

   | Result | What to do |
   |---|---|
   | `isComplete` | Show the thank-you screen (`getOrderReceived()`) |
   | `isAwaitingPayment` | The order is placed; the customer pays with the gateway's SDK, or as `actionType` says |
   | `needsConfirmation` | Confirm the card with the gateway's plugin (3D Secure), then make the same call again |
   | `needsRedirect` | Open the off-site step, then call `confirmReturn()` when the app reopens |
   | `isPending` | The gateway hasn't confirmed yet: confirm again shortly |
   | `isFailed` | Show `message`; the customer pays again with `payForOrder()` |

The whole flow, including the lock CoCart Plus takes so that a double tap, or a request sent again, can't take payment twice:

```mermaid
flowchart TD
    review["get() on the review screen<br/>(snapshots the total)"] --> update["update()<br/>show result.not_applied"]
    update --> place["placeOrder()"]
    place -- "409 cocart_checkout_total_mismatch" --> review
    place --> result{"CheckoutResult"}
    result -- "isComplete" --> thanks["getOrderReceived():<br/>the thank-you screen"]
    result -- "isAwaitingPayment" --> wallet["The customer pays with the gateway's SDK<br/>(Cash App Pay, a voucher, BLIK…)"]
    wallet -- "the gateway's webhook marks it paid" --> thanks
    result -- "needsConfirmation" --> sca["Confirm clientSecret with the<br/>gateway's SDK (3D Secure)"]
    sca -- "same input, same order" --> place
    result -- "needsRedirect" --> offsite["Send the customer to redirectUrl"]
    offsite --> back["The customer comes back to<br/>the Order Received Path"]
    back --> ret["confirmReturn()"]
    ret -- "isComplete" --> thanks
    ret -- "isPending" --> again["Confirm again shortly"]
    again --> ret
    result -- "isPending" --> again
    result -- "isFailed" --> retry["Show message"]
    retry --> pay["payForOrder()"]
    place -. "no answer, or 409<br/>cocart_payment_in_progress" .-> lost["CheckoutOutcomeUnknownException"]
    lost --> status{"getStatus()"}
    status -- "order_placed" --> thanks
    status -- "payment_required" --> pay
    status -- "in_progress" --> wait["Ask again in a few seconds"]
    wait --> status
    status -- "not_placed" --> place
```

The client never sends `placeOrder()` again by itself after a timeout, since it may already have run on the store: see [When No Answer Comes Back](#when-no-answer-comes-back).

The checkout uses the same client, and so the same cart, as `client.cart()`.

## Quick Start

Collect the card with `flutter_stripe`'s `CardField` and create a payment method:

```dart
Stripe.publishableKey = 'pk_test_…';

// In your form: CardField(onCardChanged: (details) => setState(() => _card = details))

final paymentMethod = await Stripe.instance.createPaymentMethod(
  params: const PaymentMethodParams.card(paymentMethodData: PaymentMethodData()),
);
```

Place the order:

```dart
final result = await client.checkout().placeOrder({
  'billing_address': {
    'first_name': 'Jane',
    'last_name': 'Doe',
    'address_1': '1 Main Street',
    'city': 'Paris',
    'postcode': '75001',
    'country': 'FR',
    'email': 'jane@example.com',
  },
  'shipping_method': 'flat_rate:1',
  'payment_method': 'stripe',
  'payment_data': {'wc-stripe-payment-method': paymentMethod.id},
});

if (result.isComplete) {
  showThankYou(result.orderId!, result.orderKey!);
}
```

## Showing the Checkout

Call `get()` when the review screen opens. CoCart Plus remembers the total it showed, and refuses the order if the total has changed by the time it's placed (`409 cocart_checkout_total_mismatch`), so the customer never pays an amount they didn't see. Don't call it again just before placing the order: that would take a new snapshot and defeat the check.

```dart
final checkout = await client.checkout().get();

checkout.get('items');
checkout.get('totals.total');
checkout.get('total_lines');               // display-ready lines: key, label, amount
checkout.get('payment.needs_payment');     // false when the order is free
checkout.get('delivery.needs_shipping');
checkout.get('delivery.packages');         // each package with its rates
checkout.get('customer.billing');
```

`get()` takes `currency` (the store's own, or another one a plugin on the store adds; any other is `400 cocart_invalid_currency`), `formatted: true` for prices formatted for display, and `thumb: true` for item thumbnails: `get(formatted: true)`.

Save what the customer has entered so far, without placing the order. The totals, taxes and shipping rates update to match, and the snapshot of the total moves with them:

```dart
final updated = await client.checkout().update({
  'billing_address': {'country': 'FR', 'postcode': '75001'},
  'shipping_method': 'flat_rate:1',
  'coupon_code': 'SPRING10',
  'coupon_action': 'apply', // or 'remove'
});

updated.get('result.code');        // 'checkout_updated', or 'checkout_partly_updated'
updated.get('result.not_applied'); // [{field, code, message}] for what wasn't applied
```

Show each `not_applied` entry next to its field. Every address field at fault is reported at once in the error's `fields` (see [Errors Before Payment](#errors-before-payment)).

The store's form settings: fields, required fields per country, countries, and whether guests can check out. Build your form from these. No cart needed:

```dart
final config = await client.checkout().getConfig();
config.get('fields.billing');
config.get('countries');
config.get('order_received_url');            // where customers come back after an off-site step
config.get('address_autocomplete.enabled');  // whether address search is available
config.get('store.terms_text');              // the terms checkbox text, with store.terms_links [{text, url}]
config.get('store.terms_url');
config.get('store.privacy_url');
```

The payment methods for this cart, as a list:

```dart
final methods = await client.checkout().getPaymentMethods();
for (final method in methods.toList()) {
  print('${method['id']}: ${method['title']}');
}
```

## Placing the Order

| Field | Notes |
|---|---|
| `billing_address` | `first_name`, `last_name`, `address_1`, `city`, `postcode`, `country` and `email` at least, plus what `getConfig()` marks required |
| `shipping_address` | Same fields, when shipping goes elsewhere |
| `shipping_method` | A rate ID from `delivery.packages` |
| `payment_method` | A gateway ID: `stripe`, `woocommerce_payments`, `paypal`, `bacs`, `cod`…; leave it out for a free order |
| `payment_data` | What the gateway needs, as a map (below) |
| `customer_note` | Optional |
| `create_account`, `customer_password` | Create an account for a guest, when the store allows it |
| `checkout_id` | Optional: your own ID for this checkout, 16 to 64 letters, digits, `-` or `_` (see [When No Answer Comes Back](#when-no-answer-comes-back)) |

`payment_data` carries gateway tokens only, never card numbers: the keys the WooCommerce gateway reads.

| To… | Key | Value |
|---|---|---|
| Charge a new Stripe card | `wc-stripe-payment-method` | The payment method ID (`pm_…`) |
| Charge a new WooPayments card | `wcpay-payment-method` | The payment method ID |
| Charge a saved payment method | `wc-{gateway}-payment-token` | The saved method's `id` |
| Save the new card for later | `wc-{gateway}-new-payment-method` | `true` |
| Charge a new card with WooCommerce Authorize.Net (CIM) | `wc-authorize-net-cim-credit-card-payment-nonce`, `-payment-descriptor`, `-last-four`, `-card-type`, `-expiry` | The payment nonce and descriptor from Authorize.Net's Accept SDK (not a WordPress nonce; it works once, for 15 minutes), and the card's last four digits, type (`visa`) and expiry (`12/30`) |

Offline gateways (`bacs`, `cheque`, `cod`) need no `payment_data`. A free order (`payment.needs_payment` is `false`) needs neither `payment_method` nor `payment_data`. Calling `placeOrder()` again for the same cart updates the same order rather than creating a second one.

## Reading the Result

`placeOrder()`, `payForOrder()`, `confirmReturn()`, `account().updateSubscriptionPaymentMethod()` and `account().addPaymentMethod()` return a `CheckoutResult`, read from the order (or subscription) sent back and what the payment did in its `result`. A declined card is a result, not an exception.

```dart
if (result.isComplete) {
  showThankYou(result.orderId!, result.orderKey!);
} else if (result.isAwaitingPayment) {
  await payOutside(result);            // Cash App Pay, a voucher, BLIK…
} else if (result.needsConfirmation) {
  await confirmCard(result);           // 3D Secure in the app
} else if (result.needsRedirect) {
  await openOffSite(result.redirectUrl!);
} else if (result.isPending) {
  showProcessing();                    // confirm again shortly
} else {
  showError(result.message);           // 'Your card was declined.'
}
```

`code` is what the payment did (`result.code`), as sent: `order_placed`, `action_required`, `payment_pending`, `payment_failed`, `payment_method_changed` for a subscription, or `payment_method_added` for a saved payment method. `PaymentResultCode` has them as constants. A response without a code reads as `payment_failed`, never as complete.

| Member | Meaning |
|---|---|
| `code` | `result.code`, as sent |
| `isComplete` | `order_placed` (paid, free, or on hold for review or offline payment), `payment_method_changed` or `payment_method_added`, with nothing left for the customer to do |
| `isAwaitingPayment` | `order_placed` with an action: the order is placed but the customer still pays ([Paid Outside the Checkout](#paid-outside-the-checkout)) |
| `needsConfirmation` | `action_required` with a `clientSecret`: confirm it in the app, then make the same call again |
| `needsRedirect` | `action_required` with an off-site address: open `redirectUrl`, then `confirmReturn()` |
| `isPending` | `payment_pending`: the gateway hasn't confirmed yet; confirm again shortly |
| `isFailed` | `payment_failed`: show `message`; the order can be paid again |
| `object` | `order`, `subscription` after a payment method change, or `saved_payment_method` after adding one |
| `orderId`, `orderKey`, `orderNumber`, `orderStatus` | The order (`id`, `key`, `number`, `status.code`), when `object` is `order` |
| `subscriptionId` | The subscription's `id`, when `object` is `subscription` |
| `paymentMethodId` | The saved payment method's ID, when the document is one. `null` until it is saved |
| `redirectUrl` | The off-site step for `needsRedirect`, otherwise the page to show once paid. Only ever an `https` or `http` address: anything else in the response (a `javascript:` URL, another app's link) is left out |
| `clientSecret`, `intentType` | For [3D Secure in the app](#3d-secure-in-the-app), or a payment made in the app |
| `paymentMethodType` | For `isAwaitingPayment` with Stripe: `cashapp`, `wechat_pay`, `boleto`, `oxxo` or `multibanco` |
| `message` | A message for the customer, for every code. Plain text: show it as text, not HTML |
| `errorCode` | CoCart's code to branch on, with `payment_failed` (below) |
| `gatewayErrorCode`, `gatewayMessage` | The gateway's own code and message, for your logs. Plain text |
| `actionType`, `actionData` | What the customer must do, as the gateway integration names it, e.g. `stripe_confirm_payment` or `wcpay_multibanco_voucher`, and what it needs |
| `response` | The raw `CoCartResponse`: the order, or the subscription |

Printing a `CheckoutResult` (`toString()`) leaves out `clientSecret`, `orderKey` and `redirectUrl`, so a log line doesn't carry them.

| `errorCode` | Meaning |
|---|---|
| `card_declined` | Declined, including for fraud |
| `insufficient_funds` | Not enough funds |
| `expired_card` | The card has expired |
| `incorrect_cvc`, `incorrect_number`, `incorrect_postcode` | Wrong details |
| `authentication_failed` | 3D Secure failed or was cancelled |
| `processing_error` | The gateway had a problem; try again |
| `payment_method_not_supported`, `amount_not_supported` | The gateway can't take this payment |
| `payment_failed` | The gateway didn't say why |

## 3D Secure in the App

Confirm `clientSecret` with `flutter_stripe`, then call `placeOrder()` again with the same input. It completes the same order.

```dart
Future<void> confirmCard(CheckoutResult result) async {
  if (result.intentType == 'setup_intent') {
    await Stripe.instance.handleNextActionForSetupIntent(result.clientSecret!);
  } else {
    await Stripe.instance.handleNextAction(result.clientSecret!);
  }
  // A cancelled or failed confirmation throws a StripeException.

  final retried = await client.checkout().placeOrder(order); // same input as before
  // read `retried` as above
}
```

## Paid Outside the Checkout

With some payment methods the order is placed before the customer pays, so `isAwaitingPayment` is `true` rather than `isComplete`. The cart has already been emptied.

- **With `clientSecret`** (Stripe's Cash App Pay, WeChat Pay, and Boleto, OXXO or Multibanco vouchers): hand it to `flutter_stripe` the same way as [3D Secure in the App](#3d-secure-in-the-app). It opens Cash App, shows WeChat Pay, or shows the voucher. `paymentMethodType` says which it is.
- **Without one**, `actionType` says what to show: `stripe_blik_confirmation_pending` (the customer approves in their banking app), a WooPayments Multibanco voucher (`wcpay_multibanco_voucher`, with the entity and reference in `actionData`), bank transfer instructions…

The gateway's webhook marks the order paid, so don't call `placeOrder()` again. `checkout().getStatus()` says `payment_required` until the payment goes through, then `order_placed`. A voucher is paid later, at a bank or a shop. If the customer gives up, the order stays unpaid, and `payForOrder()` takes another payment for it.

## Off-Site Steps

Some payments finish on another site: PayPal approval, or a Stripe-hosted 3D Secure page. Open it with `url_launcher`:

```dart
await launchUrl(Uri.parse(result.redirectUrl!), mode: LaunchMode.externalApplication);
```

The customer comes back to the thank-you page: the **Order Received Path** set in CoCart Plus under Settings → Checkout (`/checkout/order-received/{order_id}/` by default), on your **Front-end site URL**. To have that open your app, add an App Link (Android) and a Universal Link (iOS) for the same path. It must match the setting, so if the setting changes, the app has to change too. Then listen for it with `app_links` and hand the URL to `confirmReturn()`:

```dart
AppLinks().uriLinkStream.listen((uri) async {
  // The Order Received Path set in CoCart Plus, without {order_id}
  if (!uri.path.startsWith('/checkout/order-received/')) return;

  final result = await client.checkout().confirmReturn(uri.toString());
  if (result.isComplete) {
    showThankYou(result.orderId!, result.orderKey!);
  } else if (result.isPending) {
    showProcessing();          // call confirmReturn() again shortly
  } else {
    showError(result.message); // offer payForOrder()
  }
});
```

`confirmReturn()` sends the order key in the request body, never in the URL, and is safe to call more than once. If your link carries the order elsewhere: `confirmReturn(url, orderId: 123, orderKey: 'wc_order_…')`. `confirmOrderPayment(orderId, orderKey, returnParams)` is the low-level call behind it, and returns the response itself.

`getConfig()` gives the URL customers come back to as `order_received_url`, e.g. `https://shop.example.com/order/{order_id}?key={order_key}&order_id={order_id}`, so you know which route (or, in an app, which link) to handle.

A subscription's payment method change can send the customer off-site too (a bank, for example). They come back the same way, and the same return call finishes the change: the result's `object` is `subscription`, `code` is `payment_method_changed` once the new payment method is set (`subscriptionId` has the subscription), and `isFailed` when it wasn't confirmed.

## Saved Payment Methods

A logged-in customer's saved payment methods (empty for a guest):

```dart
final saved = await client.checkout().getSavedPaymentMethods();               // every gateway
final stripeSaved = await client.checkout().getSavedPaymentMethods(gateway: 'stripe');

for (final method in saved) {
  method.id;                    // 7
  method.gatewayId;             // 'stripe'
  method.label;                 // 'Visa ending in 4242'
  method.type;                  // 'CC'
  method.expires;               // '12/2030', or null when it has none
  method.isDefault;
  method.supportsSubscriptions; // the gateway can charge renewals (supports.subscriptions)
}
```

Pay with one with `'payment_data': {'wc-stripe-payment-token': method.id}`. To save a new card, add `'wc-stripe-new-payment-method': true`.

The order and the saved payment method must both be the logged-in customer's. Otherwise the payment fails (`payment_failed`), also when paying an unpaid order with its key.

To list, add or delete them, or choose the default, without an order, see [Saved Payment Methods](account.md#saved-payment-methods).

## The Thank-You Screen

```dart
final order = await client.checkout().getOrderReceived(orderId, orderKey);

order.get('number');
order.get('status.label');          // 'Processing'
order.get('items');
order.get('total_lines');           // display-ready lines: key, label, amount
order.get('payment.needs_payment'); // true if the customer still has to pay
```

`getOrderReceived()` takes `formatted: true` for prices formatted for display, and `metaKeys` for order meta keys to include: `getOrderReceived(orderId, orderKey, formatted: true, metaKeys: ['gift_message'])`. A wrong key, or someone else's order, is `404 cocart_order_not_found`.

## Paying for an Unpaid Order

```dart
final result = await client.checkout().payForOrder(orderId, orderKey, {
  'payment_method': 'stripe',
  'payment_data': {'wc-stripe-payment-method': paymentMethod.id},
});
```

The order key is sent in the request body, not the URL. It returns the same `CheckoutResult` as `placeOrder()`, and you read it the same way:

- a declined card is `result.isFailed`, not an exception;
- a card that needs 3D Secure gives `result.needsConfirmation`: confirm it as in [3D Secure in the App](#3d-secure-in-the-app), then call `payForOrder()` again;
- an off-site step gives `result.needsRedirect`.

An order that needs no payment, or can't be paid, is a `409` (`CoCartException`), and so is another payment still running for it (`cocart_payment_in_progress`).

## Address Autocomplete

Check `getConfig()`'s `address_autocomplete.enabled` first: without an address provider on the store, the search is `404 cocart_address_search_no_provider`.

```dart
final found = await client.checkout().searchAddresses('10 Downing', country: 'GB');

final details = await client.checkout().getAddressDetails(suggestionId, provider: found.get('provider.id'));
details.get('address'); // address_1, city, postcode, country
```

The search needs at least 3 characters, and neither call needs a cart.

## Errors Before Payment

When the store refuses the order before trying to take payment, `placeOrder()` throws a `CoCartException`. Every address field at fault is reported at once:

```dart
try {
  final result = await client.checkout().placeOrder(order);
} on CoCartException catch (e) {
  e.errorCode; // e.g. 'cocart_invalid_address_fields'
  e.fields;    // {'billing.postcode': 'Enter a valid postcode.', …}: show each next to its field
  e.field;     // the first field at fault, e.g. 'billing.postcode'
  e.message;
}
```

| Code | Meaning |
|---|---|
| `cocart_cart_empty` (409) | The cart is empty |
| `cocart_field_required`, `cocart_invalid_address_fields` | A required field is missing, or an address field is wrong, such as the postcode or country |
| `cocart_invalid_email`, `cocart_invalid_phone_number` | Invalid email or phone |
| `cocart_no_shipping_method`, `cocart_invalid_shipping_method` | No shipping method, or one that doesn't apply |
| `cocart_invalid_payment_method`, `cocart_payment_method_not_available`, `cocart_payment_method_disabled` | The payment method can't be used |
| `cocart_payment_method_no_subscription_support` | The cart has a subscription and the gateway can't renew it |
| `cocart_product_out_of_stock`, `cocart_insufficient_stock`, `cocart_product_not_purchasable`, `cocart_product_not_exists` | A product can't be bought any more |
| `cocart_invalid_coupon`, `cocart_coupon_usage_limit`, `cocart_coupon_email_restricted` | A coupon no longer applies |
| `cocart_account_exists`, `cocart_account_creation_failed` | `create_account` failed |
| `cocart_checkout_total_mismatch` | `409`: the total changed since the review screen. Get the checkout again (`get()`) and show the new total |
| `checkout_invalid_checkout_id` | The `checkout_id` you passed isn't 16 to 64 letters, digits, `-` or `_`. Refused before anything is sent |

## When No Answer Comes Back

If the connection drops, the request times out or a proxy gives up waiting, the order may or may not have been placed. The same goes for `409 cocart_payment_in_progress`: another request (a double tap, or a request sent again after a timeout) is still taking payment for the cart. Each order is sent with a random `checkout_id`, so `placeOrder()` throws `CheckoutOutcomeUnknownException` with that ID, and `getStatus()` asks CoCart Plus 2.0 how the checkout ended. Ask from the same cart, or as the same customer.

```dart
try {
  final result = await client.checkout().placeOrder(input);
} on CheckoutOutcomeUnknownException catch (e) {
  final status = await client.checkout().getStatus(e.checkoutId);
  switch (status.code) {
    case 'order_placed': // It went through: show status.orderId with status.orderKey.
    case 'payment_required': // Placed but not paid: payForOrder(status.orderId!, status.orderKey!, …).
    case 'in_progress': // Still running: ask again in a few seconds.
    case 'not_placed': // Nothing went through: placeOrder(input) again.
  }
}
```

`CheckoutStatus` has `checkoutId`, `code`, `message` (plain text, for the customer), and the order's `orderId`, `orderKey`, `orderNumber` and `orderStatus` (`status.code`), which are `null` unless the order was placed or still needs payment.

`CheckoutOutcomeUnknownException` is a `CoCartException` with the original error's message, status code and data (so `errorCode` is `cocart_payment_in_progress` for the `409`), and the original error (`NetworkException`, the proxy's 502 or 504, or the 409) as `cause`. Put your own `checkout_id` in the input if you'd rather keep it yourself.

If the gateway's webhook paid the order after a 3D Secure confirmation in the app, placing the order again reports that order as complete rather than placing another.

## Changing a Subscription's Payment Method

See [Account](account.md#changing-a-subscriptions-payment-method).
