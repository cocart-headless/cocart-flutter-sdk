import '../errors/cocart_exception.dart';
import '../http/http_client.dart';
import '../http/response.dart';
import 'checkout_result.dart';

/// Account resource — accessed via `client.account()`.
///
/// The customer's account: profile, address, orders, downloads, reviews,
/// subscriptions and email verification (CoCart Plus). All methods call raw
/// (non-namespaced) routes under `cocart/v2/my-account`, and require the
/// customer to be authenticated (Basic Auth or JWT), except [register], the
/// guest order lookups and [requestOrderWithdrawal].
class AccountResource {
  final CoCartHttpClient _http;

  AccountResource(this._http);

  static const _base = 'cocart/v2/my-account';

  String _path([String sub = '']) =>
      sub.isEmpty ? _base : '$_base/${sub.replaceAll(RegExp(r'^/+'), '')}';

  CoCartException _pluginRequired() => const CoCartException(
        'This method is only available with another CoCart plugin. '
        'Please ask support for assistance!',
        statusCode: 404,
        data: {'code': 'cocart_plugin_required'},
      );

  Future<CoCartResponse> _guard(Future<CoCartResponse> Function() send) async {
    try {
      return await send();
    } on CoCartException catch (e) {
      if (e.errorCode == 'rest_no_route') throw _pluginRequired();
      rethrow;
    }
  }

  Future<CoCartResponse> _getRaw(String sub, [Map<String, String>? params]) =>
      _guard(() => _http.getRaw(_path(sub), queryParams: params));

  Future<CoCartResponse> _postRaw(String sub, [Map<String, dynamic>? body]) =>
      _guard(() => _http.postRaw(_path(sub), body: body));

  /// The query for [params], as strings, or `null` when there are none. A
  /// list is comma-joined; `true` and `false` are sent as they read.
  static Map<String, String>? _query(Map<String, dynamic>? params) {
    final query = <String, String>{
      for (final entry in (params ?? const <String, dynamic>{}).entries)
        if (entry.value != null)
          entry.key: entry.value is List
              ? (entry.value as List).join(',')
              : '${entry.value}',
    };
    return query.isEmpty ? null : query;
  }

  /// `formatted` and `meta_keys`, the options every account document takes.
  static Map<String, dynamic> _document(
          bool? formatted, List<String>? metaKeys) =>
      {
        if (formatted != null) 'formatted': formatted,
        if (metaKeys != null) 'meta_keys': metaKeys,
      };

  // MARK: - Registration (CoCart Plus)

  /// Register a new customer. Doesn't need the customer logged in. Returns
  /// `201` with the customer and `account_created` in `result`; log in next.
  /// An email or username already used is a `409` (`cocart_account_exists`,
  /// `cocart_registration_username_exists`).
  ///
  /// The username and password are sent as `requested_username` and
  /// `requested_password`: CoCart treats non-empty `username` and `password`
  /// fields as a Basic Auth attempt. [username] is optional if the store
  /// generates usernames from the email, [password] if it generates passwords.
  Future<CoCartResponse> register(String email,
          {String? username, String? password}) =>
      _guard(() => _http.postRaw('cocart/v2/register', body: {
            'email': email,
            if (username != null) 'requested_username': username,
            if (password != null) 'requested_password': password,
          }));

  // MARK: - Profile

  /// The signed-in customer (`object` `customer`): name, email, addresses
  /// and order stats. [formatted] sends prices formatted for
  /// display, and [metaKeys] adds those customer meta keys.
  Future<CoCartResponse> getProfile(
          {bool? formatted, List<String>? metaKeys}) =>
      _getRaw('', _query(_document(formatted, metaKeys)));

  /// Save the account details: send only what changes
  /// (`account_first_name`, `account_last_name`, `account_display_name`,
  /// `account_email`). Returns the customer with `account_updated` in
  /// `result`. Every field at fault is reported at once
  /// ([CoCartException.fields]).
  Future<CoCartResponse> updateProfile(Map<String, dynamic> data) =>
      _postRaw('', data);

  /// Change the authenticated user's password (`POST my-account`). Sends
  /// only `password_current`, `password_1` and `password_2`. Returns the
  /// customer with `account_updated` in `result`. A wrong current password
  /// is `cocart_account_incorrect_current_password`.
  Future<CoCartResponse> changePassword({
    required String current,
    required String password,
    required String confirm,
  }) =>
      _postRaw('', {
        'password_current': current,
        'password_1': password,
        'password_2': confirm,
      });

  /// Save the customer's billing and/or shipping address (`billing_address`,
  /// `shipping_address`), each with unprefixed fields (`first_name`,
  /// `address_1`…).
  Future<CoCartResponse> updateAddress(Map<String, dynamic> data) =>
      _postRaw('address', data);

  // MARK: - Orders

  /// The customer's orders, newest first: `{orders, pagination}` (the totals
  /// are also in the `X-WP-Total` and `X-WP-TotalPages` headers).
  ///
  /// [params] takes `page`, `per_page`, `order`, `status` (one, or a list),
  /// `after` and `before` (ISO 8601 dates), `subscription_order_type`
  /// (`parent`, `renewal`, `switch` or `resubscribe`), `formatted` and
  /// `meta_keys` (a list). A list is sent comma-joined.
  Future<CoCartResponse> getOrders([Map<String, dynamic>? params]) =>
      _getRaw('orders', _query(params));

  /// One of the customer's orders. Someone else's order is
  /// `404 cocart_order_not_found`. [formatted] sends prices formatted for
  /// display, and [metaKeys] adds those order meta keys.
  Future<CoCartResponse> getOrder(int id,
          {bool? formatted, List<String>? metaKeys}) =>
      _getRaw('orders/$id', _query(_document(formatted, metaKeys)));

  /// A guest's order, looked up with its billing email. It comes without its
  /// `key`. Lookups are rate limited (`429 cocart_guest_lookup_rate_limited`).
  Future<CoCartResponse> getGuestOrder(int id, String email,
          {bool? formatted, List<String>? metaKeys}) =>
      _getRaw('orders/$id',
          _query({..._document(formatted, metaKeys), 'email': email}));

  /// Cancel one of the customer's orders where WooCommerce allows it (for
  /// example a pending or failed order).
  Future<CoCartResponse> cancelOrder(int id) => _postRaw('orders/$id/cancel');

  // MARK: - Downloads

  /// The files one of the customer's orders can download, as a list (read
  /// it with `toList()`).
  Future<CoCartResponse> getOrderDownloads(int id) =>
      _getRaw('orders/$id/downloads');

  /// The files a guest's order can download, looked up with its billing
  /// email, as a list (read it with `toList()`).
  Future<CoCartResponse> getGuestOrderDownloads(int id, String email) =>
      _getRaw('orders/$id/downloads', {'email': email});

  /// Every file the customer can download, as a list (read it with
  /// `toList()`).
  Future<CoCartResponse> getDownloads() => _getRaw('downloads');

  // MARK: - Reviews

  /// The customer's product reviews (`GET products/reviews/mine`).
  Future<CoCartResponse> getReviews([Map<String, String>? params]) =>
      _http.get('products/reviews/mine', queryParams: params);

  // MARK: - Email verification (CoCart Plus)

  /// Confirm a pending email change, with the key and user ID from the emailed link.
  Future<CoCartResponse> verifyEmail(String key, int userId) =>
      _getRaw('verify-email', {'key': key, 'user_id': '$userId'});

  /// Email the customer a link proving they own the account email, so
  /// WooCommerce links their past guest orders to it (WooCommerce 11+). The
  /// response's `status` is `sent`, or `throttled` (once a minute).
  Future<CoCartResponse> sendOrderEmailVerification() =>
      _postRaw('verify-order-email');

  /// Verify the email with the key and user ID from
  /// [sendOrderEmailVerification]'s link.
  Future<CoCartResponse> verifyOrderEmail(String key, int userId) =>
      _getRaw('verify-order-email', {'key': key, 'user_id': '$userId'});

  // MARK: - Subscriptions (CoCart Plus with WooCommerce Subscriptions)

  /// The customer's subscriptions, with `pagination`. [params] takes `page`,
  /// `per_page`, `order`, `status` (one, or a list), `formatted` and
  /// `meta_keys` (a list). A list is sent comma-joined.
  Future<CoCartResponse> getSubscriptions([Map<String, dynamic>? params]) =>
      _getRaw('subscriptions', _query(params));

  /// One subscription. Pass the [email] to view it as a guest. [formatted]
  /// sends prices formatted for display, and [metaKeys] adds those
  /// subscription meta keys.
  Future<CoCartResponse> getSubscription(int id,
          {String? email, bool? formatted, List<String>? metaKeys}) =>
      _getRaw(
          'subscriptions/$id',
          _query({
            ..._document(formatted, metaKeys),
            if (email != null) 'email': email,
          }));

  /// Suspend (put on hold) a subscription.
  Future<CoCartResponse> suspendSubscription(int id) =>
      _postRaw('subscriptions/$id/suspend');

  /// Cancel a subscription.
  Future<CoCartResponse> cancelSubscription(int id) =>
      _postRaw('subscriptions/$id/cancel');

  /// Reactivate a suspended subscription.
  Future<CoCartResponse> reactivateSubscription(int id) =>
      _postRaw('subscriptions/$id/reactivate');

  /// Turn automatic renewal on or off.
  Future<CoCartResponse> setSubscriptionAutoRenew(int id, bool enabled) =>
      _postRaw('subscriptions/$id/auto-renew', {'enabled': enabled});

  /// Change the payment method used for renewals: `payment_method` (gateway
  /// ID, e.g. `stripe`) with a saved card's `token_id`, or a new card in
  /// `payment_data` (the keys the gateway reads, as for
  /// `CheckoutResource.placeOrder`).
  ///
  /// Returns a [CheckoutResult] read from the subscription sent back, as
  /// checkout does: `isComplete` once changed (`payment_method_changed`,
  /// with `subscriptionId`). A new card may need 3D Secure:
  /// `needsConfirmation` gives the `clientSecret` to confirm, then call again
  /// with the same input; on `needsRedirect`, open `redirectUrl`. A declined
  /// card is a failed result, not an exception. Another change still running
  /// is `409 cocart_payment_in_progress`.
  Future<CheckoutResult> updateSubscriptionPaymentMethod(
      int id, Map<String, dynamic> data) async {
    final response = await _postRaw(
        'subscriptions/$id/payment-method', withPaymentDataPairs(data));
    return CheckoutResult.fromResponse(response);
  }

  /// Put an ended subscription's items in the cart to subscribe again
  /// (checkout follows as usual).
  Future<CoCartResponse> resubscribe(int id) =>
      _postRaw('subscriptions/$id/resubscribe');

  /// Undo [resubscribe]: restore the cart as it was before.
  Future<CoCartResponse> cancelResubscribe(int id) =>
      _guard(() => _http.deleteRaw(_path('subscriptions/$id/resubscribe')));

  // MARK: - Saved payment methods (CoCart Plus)

  /// The customer's saved payment methods, for every gateway, as a list
  /// (read it with `toList()`).
  Future<CoCartResponse> getPaymentMethods() => _getRaw('payment-methods');

  /// Save a payment method to the customer's account without an order:
  /// `payment_method` (gateway ID, e.g. `stripe`), `payment_data` (the keys
  /// the gateway reads, as for `CheckoutResource.placeOrder`), and optionally
  /// `is_default`. The gateway must support it (`supports.add_payment_method`
  /// in `CheckoutResource.getPaymentMethods`).
  ///
  /// Returns a [CheckoutResult], read as at checkout: `isComplete` once saved
  /// (`payment_method_added`, with `paymentMethodId`). A card may need 3D
  /// Secure: `needsConfirmation` gives the `clientSecret` to confirm, then
  /// call again with the same input; on `needsRedirect`, open `redirectUrl`,
  /// and call again with the same input when the customer comes back. A
  /// declined card is a failed result, not an exception. Adding another too
  /// soon is `429 cocart_rate_limit_exceeded`.
  Future<CheckoutResult> addPaymentMethod(Map<String, dynamic> data) async {
    final response =
        await _postRaw('payment-methods', withPaymentDataPairs(data));
    return CheckoutResult.fromResponse(response);
  }

  /// Delete a saved payment method. Returns it as it was, with
  /// `payment_method_deleted` in `result`. One a subscription still needs is
  /// `409 cocart_payment_method_cannot_be_deleted`.
  Future<CoCartResponse> deletePaymentMethod(int id) =>
      _guard(() => _http.deleteRaw(_path('payment-methods/$id')));

  /// Make a saved payment method the customer's default. Returns it, with
  /// `default_payment_method_set` in `result`.
  Future<CoCartResponse> setDefaultPaymentMethod(int id) =>
      _postRaw('payment-methods/$id/default');

  // MARK: - Order withdrawal (CoCart Plus)

  /// Submit an order withdrawal (right of withdrawal) request. Doesn't need
  /// the customer logged in. [data] takes `first_name`, `last_name`, `email`,
  /// `email_confirmation`, `order_number`, and optionally `withdrawal_type`
  /// (`full_order` or `specific_items_only`) and `additional_details`
  /// (required for `specific_items_only`).
  Future<CoCartResponse> requestOrderWithdrawal(Map<String, dynamic> data) =>
      _guard(() => _http.postRaw('cocart/v2/order-withdrawal', body: data));
}
