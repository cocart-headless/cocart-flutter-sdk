import 'dart:convert';

/// The `RateLimit-*` headers: [limit] requests per window, [remaining] in
/// this window, [reset] (the Unix time the window resets) and [retryAfter]
/// (seconds to wait after a 429). A value is `null` when its header wasn't sent.
class RateLimitInfo {
  final int? limit;
  final int? remaining;
  final int? reset;
  final int? retryAfter;

  const RateLimitInfo(
      {this.limit, this.remaining, this.reset, this.retryAfter});

  @override
  bool operator ==(Object other) =>
      other is RateLimitInfo &&
      other.limit == limit &&
      other.remaining == remaining &&
      other.reset == reset &&
      other.retryAfter == retryAfter;

  @override
  int get hashCode => Object.hash(limit, remaining, reset, retryAfter);

  @override
  String toString() =>
      'RateLimitInfo(limit: $limit, remaining: $remaining, reset: $reset, retryAfter: $retryAfter)';
}

/// Wraps every API response with convenience accessors.
///
/// Mirrors the TS SDK's `Response` class including dot-notation `.get()`.
class CoCartResponse {
  final Object? _body;
  final Map<String, String> _headers;
  final int statusCode;

  /// [body] is the decoded JSON: usually an object, but some routes answer
  /// with a list (categories, tags, attributes, reviews, variations).
  CoCartResponse(Object? body, Map<String, String> headers, this.statusCode)
      : _body = body,
        // Header names are case-insensitive: keep them lowercase.
        _headers = {
          for (final e in headers.entries) e.key.toLowerCase(): e.value,
        };

  Map<String, dynamic> get _data {
    final body = _body;
    return body is Map<String, dynamic> ? body : const {};
  }

  /// Dot-notation access: `response.get('totals.total')`,
  /// `response.get('items.0.name')`. A list body starts at an index:
  /// `response.get('0.name')`.
  dynamic get(String path) {
    final parts = path.split('.');
    dynamic current = _body;
    for (final part in parts) {
      if (current is Map) {
        current = current[part];
      } else if (current is List) {
        final idx = int.tryParse(part);
        if (idx == null || idx >= current.length) return null;
        current = current[idx];
      } else {
        return null;
      }
      if (current == null) return null;
    }
    return current;
  }

  /// Returns `true` if the dot-notation path resolves to a non-null value.
  bool has(String path) => get(path) != null;

  /// A response header, ignoring the name's case.
  String? getHeader(String name) => _headers[name.toLowerCase()];

  List<dynamic> getItems() => (_data['items'] as List?) ?? [];

  Map<String, dynamic> getTotals() =>
      (_data['totals'] as Map<String, dynamic>?) ?? {};

  int getItemCount() => (_data['item_count'] as int?) ?? 0;

  String? getCartKey() =>
      _headers['cart-key'] ??
      _headers['cocart-api-cart-key'] ??
      _data['cart_key'] as String?;

  String? getCartHash() => _data['cart_hash'] as String?;

  /// The notices, keyed by type (`success`, `error`, `notice`, `info`), each a
  /// list of messages, e.g. `{'success': ['“Beanie” has been added to your cart.']}`.
  /// Empty when there are none (CoCart Starter 5 sends `{}`, CoCart 4.x `[]`).
  Map<String, List<String>> getNotices() {
    final notices = _data['notices'];
    if (notices is! Map) return {};
    return notices.map((type, messages) => MapEntry(
        type.toString(),
        messages is List
            ? messages.map((m) => m.toString()).toList()
            : <String>[]));
  }

  Map<String, dynamic>? getCurrency() =>
      _data['currency'] as Map<String, dynamic>?;

  /// The shipping packages, as a list in the order CoCart sent them. Each
  /// package has its `rates` keyed by rate ID, and `chosen_method`. CoCart
  /// sends the packages keyed by package ID under `shipping.packages`; see
  /// [getShipping] for the whole field.
  List<Map<String, dynamic>> getShippingMethods() {
    final shipping = _data['shipping'];
    if (shipping is List) return _maps(shipping);
    if (shipping is Map) return _valuesOf(shipping['packages']);
    return [];
  }

  /// The cart's whole `shipping` field: `total_packages`,
  /// `show_package_details`, `has_calculated_shipping` and `packages` (keyed
  /// by package ID). `null` when the response has none.
  Map<String, dynamic>? getShipping() {
    final shipping = _data['shipping'];
    return shipping is Map<String, dynamic> ? shipping : null;
  }

  /// The cart's fees, as a list. The cart keys fees by fee ID (`{}` when
  /// there are none; `[]` from CoCart 4.x).
  List<Map<String, dynamic>> getFees() => _valuesOf(_data['fees']);

  /// The cart's `extensions`: data plugins add to the cart, such as
  /// subscription `recurring_totals` (see docs/extension-data.md). Empty when
  /// there is none.
  Map<String, dynamic> getExtensions() {
    final extensions = _data['extensions'];
    return extensions is Map<String, dynamic> ? extensions : {};
  }

  /// The `RateLimit-*` headers CoCart Plus sends when rate limiting is on.
  RateLimitInfo getRateLimit() {
    int? number(String name) {
      final value = double.tryParse(_headers[name]?.trim() ?? '');
      return value != null && value.isFinite ? value.toInt() : null;
    }

    return RateLimitInfo(
      limit: number('ratelimit-limit'),
      remaining: number('ratelimit-remaining'),
      reset: number('ratelimit-reset'),
      retryAfter: number('ratelimit-retry-after'),
    );
  }

  /// Get cart tax lines, normalized to a flat list — one entry per tax rate.
  ///
  /// CoCart Starter 5.0+ already returns `taxes` as an array. The community
  /// CoCart plugin (and older Starter versions) instead return an object
  /// keyed by the tax rate code, e.g. `{ "US-US-1": { name, price } }` —
  /// that legacy shape is detected and converted here so callers never need
  /// to branch on which plugin/version they're talking to.
  List<Map<String, dynamic>> getTaxes() {
    final raw = _data['taxes'];

    if (raw is List) {
      return raw.map((e) => e as Map<String, dynamic>).toList();
    }

    if (raw is Map) {
      return raw.entries.map((entry) {
        final tax = entry.value as Map<String, dynamic>;
        return {
          'key': entry.key,
          'name': tax['name'],
          'price': tax['price'],
        };
      }).toList();
    }

    return [];
  }

  /// Returns `true` if the cart has any tax lines.
  bool hasTaxes() => getTaxes().isNotEmpty;

  String? getCacheStatus() => _headers['cocart-cache'];

  bool isNotModified() => statusCode == 304;

  /// The body as an object; empty when the route answered with a list (see [toList]).
  Map<String, dynamic> toObject() => Map.unmodifiable(_data);

  /// The body as a list, for routes that answer with one (categories, tags,
  /// attributes, reviews, variations, payment methods, downloads); empty
  /// otherwise.
  List<dynamic> toList() {
    final body = _body;
    return body is List ? List.unmodifiable(body) : const [];
  }

  String toJson() => jsonEncode(_body ?? const {});

  static List<Map<String, dynamic>> _maps(List list) =>
      list.whereType<Map<String, dynamic>>().toList();

  /// The values of an object keyed by ID, or the elements of a list.
  static List<Map<String, dynamic>> _valuesOf(Object? value) {
    if (value is List) return _maps(value);
    if (value is Map) return _maps(value.values.toList());
    return [];
  }
}
