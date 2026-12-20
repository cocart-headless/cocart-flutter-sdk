import 'dart:math';

import '../errors/checkout_outcome_unknown_exception.dart';
import '../errors/cocart_exception.dart';
import '../errors/network_exception.dart';
import '../http/http_client.dart';
import '../http/response.dart';
import 'checkout_result.dart';

/// Checkout resource — accessed via `client.checkout()` (CoCart Plus 2.0).
///
/// Places orders and takes payment. The card never passes through this SDK:
/// the gateway's own Flutter SDK (for Stripe, flutter_stripe with your
/// publishable key) collects it and returns a payment method ID, and the
/// order is placed with that ID.
class CheckoutResource {
  final CoCartHttpClient _http;

  CheckoutResource(this._http);

  static const _route = 'cocart/v2/checkout';
  static const _api = 'cocart/v2';

  /// What `checkout_id` CoCart Plus accepts: 16 to 64 letters, digits, `-`
  /// or `_`.
  static final _checkoutIdPattern = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

  /// The checkout as it stands, like a receipt: items, coupons, fees,
  /// `totals` and `total_lines`, the payment method, the addresses, and each
  /// shipping package with its rates.
  ///
  /// Call it for the screen the customer reviews before paying: CoCart Plus
  /// remembers the total it showed, and refuses the order if the total has
  /// changed by then (`409 cocart_checkout_total_mismatch`). Don't call it
  /// just before placing the order.
  ///
  /// [currency] shows the checkout in another currency (the store's own, or
  /// one a plugin on the store adds; any other is
  /// `400 cocart_invalid_currency`), [formatted] sends prices formatted for
  /// display, and [thumb] adds each item's thumbnail.
  Future<CoCartResponse> get(
          {String? currency, bool? formatted, bool? thumb}) =>
      _http.getRaw(_route, queryParams: {
        if (currency != null) 'currency': currency,
        if (formatted != null) 'formatted': '$formatted',
        if (thumb != null) 'thumb': '$thumb',
      });

  /// Save addresses, the shipping method, the payment method, a coupon
  /// (`coupon_code` with `coupon_action` `apply` or `remove`) or the
  /// currency, without placing the order.
  ///
  /// Returns the checkout with what it did in `result`: `checkout_updated`,
  /// or `checkout_partly_updated` with what wasn't applied, and why, in
  /// `result.not_applied` (`[{field, code, message}]`). Every address field
  /// at fault is reported at once ([CoCartException.fields]).
  Future<CoCartResponse> update(Map<String, dynamic> data) =>
      _http.putRaw(_route, body: data);

  /// Create the order and attempt payment, sending `payment_data` as given
  /// (the low-level call behind [placeOrder]).
  Future<CoCartResponse> process(Map<String, dynamic> data) =>
      _http.postRaw(_route, body: data);

  /// Create the order and take payment.
  ///
  /// `payment_data` is a map of the keys the WooCommerce gateway reads, e.g.
  /// `{'wc-stripe-payment-method': paymentMethod.id}`: gateway tokens only,
  /// never card numbers. A free order needs neither it nor `payment_method`.
  /// Calling again for the same cart lands on the same order. A declined
  /// card is a failed result; errors before payment are thrown.
  ///
  /// The order is sent with a random `checkout_id`, or the one in [input]
  /// (16 to 64 letters, digits, `-` or `_`; anything else is refused with
  /// `checkout_invalid_checkout_id` before it's sent). When no answer comes
  /// back, or another request is still taking payment for the cart
  /// (`409 cocart_payment_in_progress`), the order may have been placed:
  /// this throws [CheckoutOutcomeUnknownException], and [getStatus] with its
  /// `checkoutId` tells how it ended.
  ///
  /// A total that changed since [get] or [update] is
  /// `409 cocart_checkout_total_mismatch`: get the checkout again and show
  /// the new total.
  Future<CheckoutResult> placeOrder(Map<String, dynamic> input) async {
    final checkoutId = input['checkout_id'] as String? ?? _newCheckoutId();
    if (!_checkoutIdPattern.hasMatch(checkoutId)) {
      throw const CoCartException(
        'checkout_id must be 16 to 64 letters, digits, "-" or "_".',
        data: {'code': 'checkout_invalid_checkout_id'},
      );
    }
    final metaKeys = input['meta_keys'];
    final body = withPaymentDataPairs({
      ...input,
      'checkout_id': checkoutId,
      if (metaKeys is List) 'meta_keys': metaKeys.join(','),
    });
    try {
      return CheckoutResult.fromResponse(await process(body));
    } on CoCartException catch (e) {
      if (_isLostResponse(e) || _isPaymentInProgress(e)) {
        throw CheckoutOutcomeUnknownException(e, checkoutId);
      }
      rethrow;
    }
  }

  /// How a checkout ended, when [placeOrder] threw
  /// [CheckoutOutcomeUnknownException]. Ask from the same cart, or as the
  /// same customer. [CheckoutStatus.code] is:
  ///
  /// - `order_placed`: show the order (`orderId`, `orderKey`).
  /// - `payment_required`: the order was placed but isn't paid; pay it with
  ///   [payForOrder].
  /// - `in_progress`: the checkout is still running; ask again in a few
  ///   seconds.
  /// - `not_placed`: nothing went through; place the order again.
  Future<CheckoutStatus> getStatus(String checkoutId) async {
    final data = (await _http
            .getRaw('$_route/status', queryParams: {'checkout_id': checkoutId}))
        .toObject();
    final result = data['result'];
    final order = data['order'];
    final orderId = order is Map ? order['id'] : null;
    final orderKey = order is Map ? order['key'] : null;
    final orderNumber = order is Map ? order['number'] : null;
    final status = order is Map ? order['status'] : null;
    final orderStatus = status is Map ? status['code'] : null;
    final code = result is Map ? result['code'] : null;
    final message = result is Map ? result['message'] : null;
    final sentId = data['checkout_id'];
    return CheckoutStatus(
      checkoutId: sentId is String ? sentId : checkoutId,
      code: code is String ? code : '',
      message: message is String ? message : '',
      orderId: orderId is num ? orderId.toInt() : null,
      orderKey: orderKey is String ? orderKey : null,
      orderNumber: orderNumber?.toString(),
      orderStatus: orderStatus is String ? orderStatus : null,
    );
  }

  /// A random ID for one checkout: `chk_` and 32 hex digits.
  static String _newCheckoutId() {
    final random = Random.secure();
    return 'chk_${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  /// No answer came back: the connection dropped, it timed out, or a proxy
  /// gave up.
  static bool _isLostResponse(CoCartException e) =>
      e is NetworkException || e.statusCode == 502 || e.statusCode == 504;

  /// Another request is still taking payment for the same cart, so how this
  /// one ends isn't known yet.
  static bool _isPaymentInProgress(CoCartException e) =>
      e.statusCode == 409 && e.errorCode == 'cocart_payment_in_progress';

  /// The store's form settings (no cart needed): fields, locale, countries,
  /// shipping, account and store settings, `order_received_url` for
  /// [confirmReturn], whether address search is available
  /// (`address_autocomplete.enabled`, with its `providers`), and the terms
  /// (`store.terms_text`, `store.terms_links`, `store.terms_url`,
  /// `store.privacy_url`).
  Future<CoCartResponse> getConfig() => _http.getRaw('$_route/config');

  /// The payment methods for this cart, as a list (read it with
  /// `toList()`), each with its `supports` and the customer's
  /// `saved_tokens`.
  Future<CoCartResponse> getPaymentMethods() =>
      _http.getRaw('$_route/payment-methods');

  /// A logged-in customer's saved payment methods, for every gateway or one.
  /// Pay with one as `wc-{gatewayId}-payment-token` in `payment_data`, or
  /// change a subscription's card with its `id` as `token_id`. Empty for a
  /// guest.
  Future<List<SavedPaymentMethod>> getSavedPaymentMethods(
      {String? gateway}) async {
    final methods = (await getPaymentMethods()).toList();
    final cards = <SavedPaymentMethod>[];
    for (final method in methods) {
      if (method is! Map) continue;
      final id = method['id'];
      if (id is! String || (gateway != null && id != gateway)) continue;
      final supports = method['supports'];
      final supportsSubscriptions =
          supports is Map && supports['subscriptions'] == true;
      final tokens = method['saved_tokens'];
      for (final token in tokens is List ? tokens : const []) {
        if (token is! Map) continue;
        final tokenId = token['id'];
        final expires = token['expires'];
        cards.add(SavedPaymentMethod(
          id: tokenId is int ? tokenId : int.tryParse('$tokenId') ?? 0,
          gatewayId: id,
          label: '${token['label'] ?? ''}',
          type: '${token['type'] ?? ''}',
          expires: expires is String && expires.isNotEmpty ? expires : null,
          isDefault: token['is_default'] == true,
          supportsSubscriptions: supportsSubscriptions,
        ));
      }
    }
    return cards;
  }

  /// Address suggestions (no cart needed; at least 3 characters). Without a
  /// server-side address provider it's `404
  /// cocart_address_search_no_provider`: check [getConfig]'s
  /// `address_autocomplete.enabled` first.
  Future<CoCartResponse> searchAddresses(String query,
          {String? country, String? type, String? provider}) =>
      _http.getRaw('$_api/address/search', queryParams: {
        'query': query,
        if (country != null) 'country': country,
        if (type != null) 'type': type,
        if (provider != null) 'provider': provider,
      });

  /// A suggestion's full address (no cart needed).
  Future<CoCartResponse> getAddressDetails(String addressId,
          {required String provider}) =>
      _http.getRaw('$_api/address/details',
          queryParams: {'address_id': addressId, 'provider': provider});

  /// The order, for the thank-you screen. [orderKey] must match the order's
  /// key; a wrong key, or someone else's order, is
  /// `404 cocart_order_not_found`. [formatted] sends prices formatted for
  /// display, and [metaKeys] adds those order meta keys.
  Future<CoCartResponse> getOrderReceived(int orderId, String orderKey,
          {bool? formatted, List<String>? metaKeys}) =>
      _http.getRaw('$_api/order-received/$orderId', queryParams: {
        if (formatted != null) 'formatted': '$formatted',
        if (metaKeys != null) 'meta_keys': metaKeys.join(','),
        'order_key': orderKey,
      });

  /// Take payment for an unpaid (`pending` or `failed`) order, e.g. to retry
  /// a failed payment. Read the result as for [placeOrder]: a card that
  /// needs 3D Secure gives `needsConfirmation`, then call again with the same
  /// input. A declined card is a failed result, not an exception.
  ///
  /// The order key is sent in the body, not the URL. An order that needs no
  /// payment or can't be paid is a `409`, and so is another payment still
  /// running for it (`cocart_payment_in_progress`).
  Future<CheckoutResult> payForOrder(
      int orderId, String orderKey, Map<String, dynamic> input) async {
    final response = await _http.postRaw('$_api/order-received/$orderId/pay',
        body: withPaymentDataPairs({...input, 'order_key': orderKey}));
    return CheckoutResult.fromResponse(response);
  }

  /// Finish a payment after an off-site step, from the parameters the
  /// customer came back with, passed unchanged. The order key is sent in the
  /// body. Safe to call more than once. See [confirmReturn] to do this
  /// straight from the return URL.
  Future<CoCartResponse> confirmOrderPayment(int orderId, String orderKey,
          [Map<String, String> returnParams = const {}]) =>
      _http.postRaw('$_api/order-received/$orderId/confirm',
          body: {'order_key': orderKey, 'return_params': returnParams});

  /// Finish a payment from the URL the app was opened with after an off-site
  /// step. Reads the order ID (`order_id`) and key (`key`) from the URL and
  /// forwards every query parameter. `isPending` means the gateway hasn't
  /// confirmed yet: call again shortly. Safe to call more than once.
  Future<CheckoutResult> confirmReturn(String url,
      {int? orderId, String? orderKey}) async {
    final params = Uri.parse(url).queryParameters;
    final id = orderId ?? int.tryParse(params['order_id'] ?? '') ?? 0;
    final key = orderKey ?? params['key'] ?? '';

    if (id <= 0 || key.isEmpty) {
      throw const CoCartException(
        'The return URL has no order ID or order key. '
        'Pass them if your link carries them elsewhere.',
        data: {'code': 'checkout_return_missing_order'},
      );
    }

    return CheckoutResult.fromResponse(
        await confirmOrderPayment(id, key, params));
  }
}
