import '../http/response.dart';

/// What a call that takes payment did: `result.code` (CoCart Plus 2.0).
///
/// [CheckoutResult.code] is the value as sent, so a value a store or gateway
/// adds still comes through as it is; these are the ones CoCart Plus sends.
abstract final class PaymentResultCode {
  /// Paid, nothing to pay, or held for review or offline payment.
  static const orderPlaced = 'order_placed';

  /// The customer must do something first, e.g. 3D Secure. See
  /// [CheckoutResult.actionType].
  static const actionRequired = 'action_required';

  /// The gateway hasn't confirmed the payment yet.
  static const paymentPending = 'payment_pending';

  /// The gateway declined the payment. See [CheckoutResult.errorCode].
  static const paymentFailed = 'payment_failed';

  /// A subscription's payment method changed.
  static const paymentMethodChanged = 'payment_method_changed';

  /// A payment method was saved to the customer's account.
  static const paymentMethodAdded = 'payment_method_added';
}

/// The outcome of a call that takes payment: placing an order, paying for an
/// unpaid order, returning from an off-site step, changing a subscription's
/// payment method, or saving a payment method to the customer's account
/// (CoCart Plus 2.0).
///
/// Read from the response's `result`. A declined card is a result
/// ([isFailed]), not an exception: exceptions are kept for requests the store
/// refuses before it tries to take payment.
class CheckoutResult {
  /// `result.code`: `order_placed`, `action_required`, `payment_pending`,
  /// `payment_failed`, `payment_method_changed` for a subscription, or
  /// `payment_method_added` for a saved payment method (see
  /// [PaymentResultCode]). A response without one reads as `payment_failed`.
  final String code;

  /// The document returned: `order`, `subscription` after a subscription's
  /// payment method change, or `saved_payment_method` after adding one.
  final String? object;

  /// The order's ID, when the document is an order.
  final int? orderId;

  /// The order's key, needed to view or pay for it as a guest.
  final String? orderKey;

  /// The order number, for display. Can differ from the ID.
  final String? orderNumber;

  /// The order's status code, e.g. `processing`, `on-hold` or `pending`.
  final String? orderStatus;

  /// The subscription's ID, when the document is a subscription.
  final int? subscriptionId;

  /// The saved payment method's ID, when the document is one. `null` until it
  /// is saved.
  final int? paymentMethodId;

  /// Where to send the customer: the off-site step when [needsRedirect],
  /// otherwise the page to show once the payment is done (the order-received
  /// page, or the gateway's own). Only ever an https or http address.
  final String? redirectUrl;

  /// For an in-app step (3D Secure), or a payment the customer makes in the
  /// app: give it to the gateway's SDK.
  final String? clientSecret;

  /// `payment_intent` or `setup_intent`, alongside [clientSecret].
  final String? intentType;

  /// The Stripe payment method to pay with when [isAwaitingPayment]:
  /// `cashapp`, `wechat_pay`, `boleto`, `oxxo` or `multibanco`.
  final String? paymentMethodType;

  /// A message for the customer, for every code: why a payment failed, or
  /// that the order was received. Plain text.
  final String? message;

  /// CoCart's code for why the payment failed: `card_declined`,
  /// `insufficient_funds`… or `payment_failed`.
  final String? errorCode;

  /// The gateway's own error code, for logging.
  final String? gatewayErrorCode;

  /// The gateway's own message, for logging.
  final String? gatewayMessage;

  /// What the customer must do, as the gateway integration names it, e.g.
  /// `stripe_confirm_payment` or `stripe_voucher_payment`.
  final String? actionType;

  /// What the action needs, e.g. `client_secret` or `redirect`.
  final Map<String, dynamic>? actionData;

  /// The raw response: the order, the subscription, or the saved payment
  /// method.
  final CoCartResponse response;

  const CheckoutResult({
    required this.code,
    this.object,
    this.orderId,
    this.orderKey,
    this.orderNumber,
    this.orderStatus,
    this.subscriptionId,
    this.paymentMethodId,
    this.redirectUrl,
    this.clientSecret,
    this.intentType,
    this.paymentMethodType,
    this.message,
    this.errorCode,
    this.gatewayErrorCode,
    this.gatewayMessage,
    this.actionType,
    this.actionData,
    required this.response,
  });

  /// Paid, nothing to pay, or held for review or offline payment: the order
  /// is placed (or the subscription's payment method changed, or the payment
  /// method was saved).
  bool get isComplete =>
      (code == PaymentResultCode.orderPlaced ||
          code == PaymentResultCode.paymentMethodChanged ||
          code == PaymentResultCode.paymentMethodAdded) &&
      actionType == null;

  /// The order is placed but not paid yet: the customer pays outside the
  /// checkout. With [clientSecret], pay in the app with the gateway's SDK for
  /// [paymentMethodType] (Cash App Pay, WeChat Pay, a Boleto, OXXO or
  /// Multibanco voucher); otherwise [actionType] says what to show
  /// (`stripe_blik_confirmation_pending`: approve in the banking app; bank
  /// transfer instructions…). The gateway's webhook marks the order paid, so
  /// don't place the order again.
  bool get isAwaitingPayment =>
      code == PaymentResultCode.orderPlaced && actionType != null;

  /// The card needs an in-app step (3D Secure): confirm [clientSecret] with
  /// the gateway's SDK, then make the same call again.
  bool get needsConfirmation =>
      code == PaymentResultCode.actionRequired && clientSecret != null;

  /// The payment needs an off-site step: open [redirectUrl], then call
  /// `confirmReturn()` when the customer comes back.
  bool get needsRedirect =>
      code == PaymentResultCode.actionRequired &&
      clientSecret == null &&
      _webUrl(actionData?['redirect']) != null;

  /// The gateway hasn't confirmed the payment yet. Confirm again shortly, or
  /// check the order.
  bool get isPending => code == PaymentResultCode.paymentPending;

  /// The payment was declined or couldn't be taken. Show [message]; the
  /// order can be paid again.
  bool get isFailed => code == PaymentResultCode.paymentFailed;

  /// Reads the document a call that takes payment returns, with what the
  /// payment did in `result`.
  factory CheckoutResult.fromResponse(CoCartResponse response) {
    final data = response.toObject();
    final result = _map(data['result']) ?? const <String, dynamic>{};
    final action = _map(result['action']);
    final actionData = _map(action?['data']);
    final error = _map(result['error']);
    final object = _text(data['object']);
    final isOrder =
        object != 'subscription' && object != 'saved_payment_method';
    final code = _text(result['code']) ?? PaymentResultCode.paymentFailed;
    final status = _map(data['status']);
    final number = _text(data['number']) ??
        (_integer(data['number']) != null ? '${data['number']}' : null);
    final offSite = _webUrl(actionData?['redirect']);

    return CheckoutResult(
      code: code,
      object: object,
      orderId: isOrder ? _integer(data['id']) : null,
      orderKey: isOrder ? _text(data['key']) : null,
      orderNumber: isOrder ? number : null,
      orderStatus: isOrder ? _text(status?['code']) : null,
      subscriptionId: object == 'subscription' ? _integer(data['id']) : null,
      paymentMethodId:
          object == 'saved_payment_method' ? _integer(data['id']) : null,
      redirectUrl: code == PaymentResultCode.actionRequired
          ? offSite ?? _webUrl(result['redirect_url'])
          : _webUrl(result['redirect_url']) ?? offSite,
      clientSecret: _text(actionData?['client_secret']),
      intentType: _text(actionData?['intent_type']),
      paymentMethodType: _text(actionData?['payment_method_type']),
      message: _text(result['message']),
      errorCode: _text(error?['code']),
      gatewayErrorCode: _text(error?['gateway_code']),
      gatewayMessage: _text(error?['gateway_message']),
      actionType: _text(action?['type']),
      actionData: actionData,
      response: response,
    );
  }

  /// Leaves out [clientSecret], [orderKey], [redirectUrl] (which can carry
  /// the order key), [actionData] and [response], so printing or logging a
  /// result doesn't expose them.
  @override
  String toString() => 'CheckoutResult(code: $code, object: $object, '
      'orderId: $orderId, orderNumber: $orderNumber, '
      'orderStatus: $orderStatus, subscriptionId: $subscriptionId, '
      'paymentMethodId: $paymentMethodId, '
      'actionType: $actionType, message: $message, errorCode: $errorCode)';

  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static int? _integer(Object? value) {
    if (value is int) return value;
    if (value is String && value.isNotEmpty) return int.tryParse(value);
    return null;
  }

  static final _webUrlPattern =
      RegExp(r'^https?://[^\s/?#]', caseSensitive: false);

  /// A web address the customer can be sent to: https or http only. Anything
  /// else (`javascript:`, `data:`, another app's link, a relative path) is left
  /// out, so a response can't make the app run script or open another app.
  static String? _webUrl(Object? value) {
    final url = _text(value);
    return url != null && _webUrlPattern.hasMatch(url) ? url : null;
  }

  static Map<String, dynamic>? _map(Object? value) =>
      value is Map<String, dynamic> ? value : null;
}

/// How a checkout ended, from `checkout().getStatus()`. The order fields are
/// `null` unless the order was placed or still needs payment.
class CheckoutStatus {
  /// The `checkout_id` asked about.
  final String checkoutId;

  /// `order_placed` (show the order), `payment_required` (the order was
  /// placed but isn't paid: pay it with `payForOrder()`), `in_progress` (the
  /// checkout is still running: ask again in a few seconds) or `not_placed`
  /// (nothing went through: place the order again).
  final String code;

  /// A message for the customer. Plain text.
  final String message;
  final int? orderId;
  final String? orderKey;
  final String? orderNumber;

  /// The order's status code, e.g. `processing` or `pending`.
  final String? orderStatus;

  const CheckoutStatus({
    required this.checkoutId,
    required this.code,
    required this.message,
    this.orderId,
    this.orderKey,
    this.orderNumber,
    this.orderStatus,
  });

  /// Leaves out [orderKey].
  @override
  String toString() => 'CheckoutStatus(checkoutId: $checkoutId, code: $code, '
      'orderId: $orderId, orderNumber: $orderNumber, '
      'orderStatus: $orderStatus)';
}

/// A logged-in customer's saved payment method, from
/// `CheckoutResource.getSavedPaymentMethods()`.
class SavedPaymentMethod {
  /// Pay with it as `wc-{gatewayId}-payment-token` in `payment_data`, or pass
  /// it as `token_id` to change a subscription's card.
  final int id;

  /// The payment method (gateway) it belongs to, e.g. `stripe`.
  final String gatewayId;

  /// The method as the customer sees it, e.g. "Visa ending in 4242".
  final String label;
  final String type;

  /// `MM/YYYY`, or `null` when it has no expiry.
  final String? expires;
  final bool isDefault;

  /// The gateway can charge subscription renewals with it
  /// (`supports.subscriptions`).
  final bool supportsSubscriptions;

  const SavedPaymentMethod({
    required this.id,
    required this.gatewayId,
    required this.label,
    required this.type,
    required this.expires,
    required this.isDefault,
    required this.supportsSubscriptions,
  });

  @override
  bool operator ==(Object other) =>
      other is SavedPaymentMethod &&
      other.id == id &&
      other.gatewayId == gatewayId &&
      other.label == label &&
      other.type == type &&
      other.expires == expires &&
      other.isDefault == isDefault &&
      other.supportsSubscriptions == supportsSubscriptions;

  @override
  int get hashCode => Object.hash(
      id, gatewayId, label, type, expires, isDefault, supportsSubscriptions);

  @override
  String toString() =>
      'SavedPaymentMethod(id: $id, gatewayId: $gatewayId, label: $label)';
}

/// Turns a `payment_data` map into the `{key, value}` pairs the API takes. A
/// list passes through as it is.
Object? paymentDataPairs(Object? data) => data is Map
    ? [
        for (final entry in data.entries)
          {'key': entry.key.toString(), 'value': entry.value},
      ]
    : data;

Map<String, dynamic> withPaymentDataPairs(Map<String, dynamic> input) =>
    input.containsKey('payment_data')
        ? {...input, 'payment_data': paymentDataPairs(input['payment_data'])}
        : input;
