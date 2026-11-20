import 'cocart_exception.dart';

/// `placeOrder()` sent the order but how it ended isn't known: no answer came
/// back (the connection dropped, the request timed out, or a proxy gave up
/// waiting), or another request is still taking payment for the cart
/// (`409 cocart_payment_in_progress`). The order may or may not have been
/// placed. Don't place it again blindly: ask
/// `checkout().getStatus(checkoutId)` how it ended.
///
/// Keeps the original error's message, status code and data (so
/// [errorCode] is the original one, e.g. `cocart_payment_in_progress`), and
/// the error itself in [cause].
class CheckoutOutcomeUnknownException extends CoCartException {
  /// The `checkout_id` the order was sent with.
  final String checkoutId;

  /// The error the request failed with.
  final CoCartException cause;

  CheckoutOutcomeUnknownException(this.cause, this.checkoutId)
      : super(cause.message, statusCode: cause.statusCode, data: cause.data);

  @override
  String toString() => 'CheckoutOutcomeUnknownException: $message';
}
