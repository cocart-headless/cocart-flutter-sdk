/// Base exception for all CoCart SDK errors.
class CoCartException implements Exception {
  final String message;
  final int? statusCode;
  final Map<String, dynamic>? data;

  const CoCartException(this.message, {this.statusCode, this.data});

  /// The API error code, e.g. `cocart_item_not_in_cart`, or `null`.
  String? get errorCode => data?['code'] as String?;

  /// The cart sent with the error, when CoCart sends one:
  /// `cocart_item_not_in_cart` (an item key that isn't in the cart) carries
  /// the cart as it is now, so you can show it without another request.
  /// `null` otherwise.
  Map<String, dynamic>? getCart() {
    final details = data?['data'];
    final cart = details is Map ? details['cart'] : null;
    return cart is Map<String, dynamic> && cart.isNotEmpty ? cart : null;
  }

  /// Every field at fault, by path (e.g. `billing.postcode`), with its
  /// message: CoCart Plus checks a whole form at once (`data.fields`). Empty
  /// when the error isn't about fields.
  Map<String, String> get fields {
    final raw = _details?['fields'];
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.value is String) '${entry.key}': entry.value as String,
    };
  }

  /// The first field at fault, as a path such as `billing.postcode`
  /// (`data.field`), or `null`.
  String? get field {
    final field = _details?['field'];
    return field is String && field.isNotEmpty ? field : null;
  }

  /// The underlying plugin's own reason, when there is one (`data.reason`),
  /// or `null`.
  String? get reason {
    final reason = _details?['reason'];
    return reason is String && reason.isNotEmpty ? reason : null;
  }

  Map<dynamic, dynamic>? get _details {
    final details = data?['data'];
    return details is Map ? details : null;
  }

  @override
  String toString() => 'CoCartException: $message';
}
