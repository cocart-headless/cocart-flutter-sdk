import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../auth/auth_manager.dart';
import '../cocart_options.dart';
import '../errors/auth_exception.dart';
import '../errors/cocart_exception.dart';
import '../errors/network_exception.dart';
import '../errors/rate_limit_exception.dart';
import '../errors/two_factor_auth_required_exception.dart';
import '../errors/validation_error.dart';
import 'response.dart';

/// A cached GET response: the ETag that produced it, plus the body/headers
/// to serve back whenever the server later responds `304 Not Modified`.
class _CachedETagEntry {
  final String etag;
  final Object? body;
  final Map<String, String> headers;

  const _CachedETagEntry(this.etag, this.body, this.headers);
}

/// HTTP client wrapping the `http` package with retries, ETag, and events.
///
/// Mirrors the TS SDK's fetch wrapper.
class CoCartHttpClient {
  final String _siteUrl;
  final CoCartOptions _options;
  final AuthManager _auth;
  final http.Client _client;

  final Map<String, List<Function>> _listeners = {};
  final Map<String, _CachedETagEntry> _etagCache = {};
  final Map<String, Future<CoCartResponse>> _inFlightGetRequests = {};
  final math.Random _random = math.Random();

  CoCartHttpClient(this._siteUrl, this._options, this._auth,
      [http.Client? client])
      : _client = client ?? http.Client();

  /// Registers an event listener. Events: `request`, `response`, `error`.
  void on(String event, Function handler) {
    _listeners.putIfAbsent(event, () => []).add(handler);
  }

  void _emit(String event, Map<String, dynamic> data) {
    final handlers = _listeners[event];
    if (handlers != null) {
      for (final handler in handlers) {
        handler(data);
      }
    }
  }

  /// Builds the full URL for a namespaced endpoint.
  Uri _buildUrl(String endpoint, {Map<String, String>? queryParams}) {
    final base = _siteUrl.replaceAll(RegExp(r'/+$'), '');
    final prefix = _options.restPrefix;
    final ns = _options.namespace;
    final path = '$base/$prefix/$ns/v2/$endpoint';

    final params = <String, String>{};
    if (queryParams != null) params.addAll(queryParams);

    // Append cart key for guest sessions
    final cartKey = _auth.cartKey;
    if (cartKey != null) {
      params['cart_key'] = cartKey;
    }

    return Uri.parse(path)
        .replace(queryParameters: params.isNotEmpty ? params : null);
  }

  /// Builds a URL for raw (non-namespaced) endpoints like JWT routes, with
  /// the guest cart key unless [includeCartKey] is false.
  Uri _buildRawUrl(String endpoint,
      {Map<String, String>? queryParams, bool includeCartKey = true}) {
    final base = _siteUrl.replaceAll(RegExp(r'/+$'), '');
    final prefix = _options.restPrefix;
    final path = '$base/$prefix/$endpoint';

    final params = <String, String>{...?queryParams};
    final cartKey = includeCartKey ? _auth.cartKey : null;
    if (cartKey != null) {
      params['cart_key'] = cartKey;
    }

    return Uri.parse(path)
        .replace(queryParameters: params.isNotEmpty ? params : null);
  }

  Map<String, String> _buildHeaders(
      {bool isJson = true, bool includeCartKey = true}) {
    final headers = <String, String>{
      'Accept': 'application/json',
      ..._options.extraHeaders,
    };

    if (isJson) {
      headers['Content-Type'] = 'application/json';
    }

    final authHeader = _auth.buildAuthHeader();
    if (authHeader != null) {
      headers[_options.authHeaderName] = authHeader;
    }

    // Cart key header — send only the header name the configured plugin
    // actually recognizes, not both.
    final cartKey = includeCartKey ? _auth.cartKey : null;
    if (cartKey != null) {
      final cartKeyHeader =
          _options.mainPlugin == 'legacy' ? 'CoCart-API-Cart-Key' : 'Cart-Key';
      headers[cartKeyHeader] = cartKey;
    }

    return headers;
  }

  Future<CoCartResponse> get(String endpoint,
      {Map<String, String>? queryParams}) {
    return _withInvalidCartRetry(
        () => _request('GET', _buildUrl(endpoint, queryParams: queryParams)));
  }

  Future<CoCartResponse> post(String endpoint,
      {Map<String, dynamic>? body, Map<String, String>? queryParams}) {
    return _withInvalidCartRetry(() => _request(
        'POST', _buildUrl(endpoint, queryParams: queryParams),
        body: body));
  }

  Future<CoCartResponse> put(String endpoint, {Map<String, dynamic>? body}) {
    return _withInvalidCartRetry(
        () => _request('PUT', _buildUrl(endpoint), body: body));
  }

  Future<CoCartResponse> delete(String endpoint,
      {Map<String, String>? queryParams}) {
    return _withInvalidCartRetry(() =>
        _request('DELETE', _buildUrl(endpoint, queryParams: queryParams)));
  }

  /// If a guest's cart no longer exists (CoCart Starter 5 refuses the cart
  /// key with `cocart_invalid_cart`, for example after the cart expired),
  /// the stored cart key is forgotten and the request retried once as a new
  /// guest.
  Future<CoCartResponse> _withInvalidCartRetry(
      Future<CoCartResponse> Function() send) async {
    try {
      return await send();
    } on CoCartException catch (e) {
      // The stored guest cart no longer exists (e.g. it expired). CoCart
      // refuses the request before running it, so forget the key and retry
      // once as a new guest.
      if (e.errorCode != 'cocart_invalid_cart' || _auth.cartKey == null) {
        rethrow;
      }
      await _auth.forgetCartKey();
      return send();
    }
  }

  /// GET from a raw (non-namespaced) endpoint (e.g. account routes).
  ///
  /// Pass [includeCartKey] false for routes that refuse a cart key
  /// (`products/{id}/shipping-rates`).
  ///
  /// A raw request emits the same events as the others and names its route
  /// in error messages, but is never sent again: a raw request can take
  /// payment.
  Future<CoCartResponse> getRaw(String endpoint,
      {Map<String, String>? queryParams, bool includeCartKey = true}) {
    final url = _buildRawUrl(endpoint,
        queryParams: queryParams, includeCartKey: includeCartKey);
    return _request('GET', url, includeCartKey: includeCartKey, raw: true);
  }

  /// POST to a raw (non-namespaced) endpoint (e.g. JWT routes).
  Future<CoCartResponse> postRaw(String endpoint,
      {Map<String, dynamic>? body, Map<String, String>? queryParams}) {
    return _request('POST', _buildRawUrl(endpoint, queryParams: queryParams),
        body: body, raw: true);
  }

  /// PUT to a raw (non-namespaced) endpoint.
  Future<CoCartResponse> putRaw(String endpoint, {Map<String, dynamic>? body}) {
    return _request('PUT', _buildRawUrl(endpoint), body: body, raw: true);
  }

  /// DELETE a raw (non-namespaced) endpoint.
  Future<CoCartResponse> deleteRaw(String endpoint) {
    return _request('DELETE', _buildRawUrl(endpoint), raw: true);
  }

  /// Dispatch multiple sub-requests in a single call via `{namespace}/batch`
  /// (requires CoCart Plus). Each request is `{method, path, body?}`.
  Future<CoCartResponse> batch(List<Map<String, dynamic>> requests) async {
    if (requests.isEmpty) {
      throw const ValidationError('batch() requires at least one request.');
    }

    try {
      return await postRaw('${_options.namespace}/batch',
          body: {'requests': requests});
    } on CoCartException catch (e) {
      if (e.data?['code'] == 'rest_no_route') {
        throw const CoCartException(
          'This method is only available with another CoCart plugin. '
          'Please ask support for assistance!',
          statusCode: 404,
        );
      }
      rethrow;
    }
  }

  /// Coalesces concurrent identical GET requests (same built URL) into a
  /// single shared in-flight future so simultaneous callers share one
  /// network round trip.
  Future<CoCartResponse> _request(String method, Uri url,
      {Map<String, dynamic>? body,
      bool includeCartKey = true,
      bool raw = false}) {
    if (method != 'GET') {
      return _performRequest(method, url,
          body: body, includeCartKey: includeCartKey, raw: raw);
    }

    final key = url.toString();
    final inFlight = _inFlightGetRequests[key];
    if (inFlight != null) {
      return inFlight;
    }

    final future = _performRequest(method, url,
        body: body, includeCartKey: includeCartKey, raw: raw);
    _inFlightGetRequests[key] = future;
    // whenComplete() returns a *new* derived future; the caller only ever
    // awaits `future` itself, so if the request fails this derived future's
    // rejection would otherwise go unobserved and surface as an unrelated
    // top-level unhandled error. ignore() marks that intentional.
    future.whenComplete(() => _inFlightGetRequests.remove(key)).ignore();
    return future;
  }

  /// Sends one request. Events carry the raw URL: a listener must not
  /// forward it anywhere, as its query can hold the cart key, an order key
  /// or an email address. Debug output hides every query value.
  ///
  /// A [raw] request (a full REST route) names its route in error messages
  /// and is never sent again.
  Future<CoCartResponse> _performRequest(String method, Uri url,
      {Map<String, dynamic>? body,
      bool includeCartKey = true,
      bool raw = false}) async {
    final headers = _buildHeaders(includeCartKey: includeCartKey);

    // ETag support
    if (_options.etag && method == 'GET') {
      final cached = _etagCache[url.toString()];
      if (cached != null) {
        headers['If-None-Match'] = cached.etag;
      }
    }

    _emit('request', {'method': method, 'url': url.toString()});

    final stopwatch = Stopwatch()..start();
    int attempt = 0;
    final maxAttempts = _options.maxRetries + 1;

    while (attempt < maxAttempts) {
      attempt++;
      try {
        final http.Response response;

        switch (method) {
          case 'GET':
            response = await _client
                .get(url, headers: headers)
                .timeout(_options.timeout);
          case 'POST':
            response = await _client
                .post(url,
                    headers: headers,
                    body: body != null ? jsonEncode(body) : null)
                .timeout(_options.timeout);
          case 'PUT':
            response = await _client
                .put(url,
                    headers: headers,
                    body: body != null ? jsonEncode(body) : null)
                .timeout(_options.timeout);
          case 'DELETE':
            response = await _client
                .delete(url, headers: headers)
                .timeout(_options.timeout);
          default:
            throw CoCartException('Unsupported HTTP method: $method');
        }

        stopwatch.stop();

        // Handle 304 Not Modified — serve back the body/headers cached
        // alongside the ETag that produced the match, since a 304 has no
        // body of its own. Falls back to an empty response if we somehow
        // have no cache entry for this URL.
        if (response.statusCode == 304) {
          final cached = _etagCache[url.toString()];
          final result = CoCartResponse(
              cached?.body ?? {}, cached?.headers ?? response.headers, 304);
          _emit('response', {
            'method': method,
            'url': url.toString(),
            'status': 304,
            'duration': stopwatch.elapsedMilliseconds,
            'response': result,
          });
          return result;
        }

        // Some routes answer with a list (categories, tags, attributes,
        // reviews, variations, sessions, payment methods, downloads): keep
        // the body whatever its shape.
        // An error page that isn't JSON (a proxy's 502 or 504) still reports
        // its status code.
        Object? decoded;
        try {
          decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
        } on FormatException {
          if (response.statusCode < 400) rethrow;
        }
        final Map<String, dynamic> data =
            decoded is Map<String, dynamic> ? decoded : {};

        // Handle error responses
        if (response.statusCode >= 400) {
          final error = _errorFor(response, data, method, url, raw);
          _emit('error', {
            'method': method,
            'url': url.toString(),
            'error': error.toString(),
          });
          throw error;
        }

        // Cache the ETag + body together from a fresh (non-304) GET so a
        // later 304 can be resolved to real data instead of an empty body.
        // A response marked `no-store` or `private` (CoCart Plus checkout,
        // order and account responses) isn't kept.
        if (_options.etag &&
            method == 'GET' &&
            _mayStore(_header(response.headers, 'cache-control'))) {
          final etag = _header(response.headers, 'etag');
          if (etag != null) {
            _etagCache[url.toString()] =
                _CachedETagEntry(etag, decoded, response.headers);
          }
        }

        // Capture cart key from response
        _auth.captureCartKey(data, response.headers);

        final result = CoCartResponse(
            decoded ?? data, response.headers, response.statusCode);

        // Apply response transformer if configured
        final transformed = _options.responseTransformer != null
            ? _options.responseTransformer!(result)
            : result;

        _emit('response', {
          'method': method,
          'url': url.toString(),
          'status': response.statusCode,
          'duration': stopwatch.elapsedMilliseconds,
          'response': result,
        });

        if (_options.debug) {
          // ignore: avoid_print
          print('[CoCart] $method ${_redactQuery(url)} → '
              '${response.statusCode} (${stopwatch.elapsedMilliseconds}ms)');
        }

        return transformed;
      } on CoCartException {
        rethrow;
      } catch (e) {
        // Only a GET is sent again: a request that changes something may have
        // run before the connection dropped, and running it twice could, for
        // example, charge a card twice. A raw request is never sent again.
        if (attempt >= maxAttempts || method != 'GET' || raw) {
          // The http package's errors name the full URL, query string (cart
          // key) included: keep only the URL's path in the message.
          final error = NetworkException(
              'Request failed after $attempt attempt${attempt == 1 ? '' : 's'}: '
              '${_safeErrorMessage(e.toString())}');
          _emit('error', {
            'method': method,
            'url': url.toString(),
            'error': error.toString(),
          });
          throw error;
        }
        // Retry after an exponential backoff delay (with jitter).
        final delay = _retryDelay(attempt);
        if (_options.debug) {
          // ignore: avoid_print
          print('[CoCart] Retry $attempt/$maxAttempts '
              'for $method ${_redactQuery(url)} after ${delay.inMilliseconds}ms');
        }
        await Future.delayed(delay);
      }
    }

    throw const NetworkException('Request failed');
  }

  /// The exception for an error response: `401` with `cocart_2fa_required`
  /// is [TwoFactorAuthRequiredException], `401` and `403` are
  /// [AuthException], `429` is [RateLimitException], and anything else
  /// (a refused state `409`, the server's fault `5xx`…) is
  /// [CoCartException]. A [raw] request's message names its method and
  /// route.
  CoCartException _errorFor(http.Response response, Map<String, dynamic> data,
      String method, Uri url, bool raw) {
    final status = response.statusCode;
    final apiMessage = data['message'] as String? ??
        (status == 429 ? 'Rate limit exceeded' : 'Request failed');
    final code = data['code'] as String?;
    final message = raw
        ? '$method ${_routePath(url)}: $apiMessage'
            '${code != null ? ' [$code]' : ''}'
        : apiMessage;

    if (status == 401 && code == 'cocart_2fa_required') {
      final inner = (data['data'] is Map<String, dynamic>
          ? data['data'] as Map<String, dynamic>
          : data);
      final providers =
          (inner['available_providers'] as List?)?.cast<String>() ?? [];
      return TwoFactorAuthRequiredException(
        message,
        statusCode: 401,
        data: data,
        availableProviders: providers,
        defaultProvider: inner['default_provider'] as String?,
        emailSent: inner['email_sent'] as bool? ?? false,
      );
    }

    if (status == 401 || status == 403) {
      return AuthException(message, statusCode: status, data: data);
    }

    // A rate limit is never a validation error, whatever its code says.
    if (status == 429) {
      final retryAfter = _retryAfterHeader(response.headers);
      // Adding a payment method too soon only says the wait in the body
      // (`data.retry_after`).
      final details = data['data'];
      final wait = details is Map ? details['retry_after'] : null;
      return RateLimitException(
        message,
        retryAfter: retryAfter != null
            ? Duration(seconds: int.tryParse(retryAfter.trim()) ?? 60)
            : wait is int
                ? Duration(seconds: wait)
                : null,
        statusCode: 429,
        data: data,
      );
    }

    // A refused state (409) or the server's fault (5xx) is the base error,
    // whatever its code says (e.g. `cocart_order_invalid_status` is a 409).
    return CoCartException(message, statusCode: status, data: data);
  }

  /// Computes the delay before the next retry attempt: exponential backoff
  /// (`min(2^(attempt-1), 30)` seconds) with ±20% jitter applied on top, so
  /// many clients retrying at once don't re-collide on the same schedule.
  /// When a [response] asks for a wait (`RateLimit-Retry-After`, which
  /// CoCart Plus sends, or `Retry-After` from a proxy), that's the delay,
  /// capped at 60 seconds.
  Duration _retryDelay(int attempt, [http.Response? response]) {
    final retryAfter =
        response != null ? _retryAfterHeader(response.headers) : null;
    final retryAfterSeconds =
        retryAfter != null ? int.tryParse(retryAfter.trim()) : null;
    if (retryAfterSeconds != null) {
      return Duration(seconds: math.min(retryAfterSeconds, 60));
    }

    final baseMs = math.min(math.pow(2, attempt - 1).toDouble(), 30.0) * 1000;
    final jitter = 0.8 + _random.nextDouble() * 0.4;
    return Duration(milliseconds: (baseMs * jitter).round());
  }

  /// How long a response asks to wait, in seconds: CoCart Plus sends
  /// `RateLimit-Retry-After`; a proxy may send `Retry-After`.
  static String? _retryAfterHeader(Map<String, String> headers) =>
      _header(headers, 'ratelimit-retry-after') ??
      _header(headers, 'retry-after');

  /// A header's value, ignoring the name's case. [name] is lowercase.
  static String? _header(Map<String, String> headers, String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }

  static final _noStore = RegExp(r'(^|[\s,])(no-store|private)([\s,;=]|$)',
      caseSensitive: false);

  /// Whether a response may be kept in the ETag cache: not when
  /// `Cache-Control` says `no-store` or `private`.
  static bool _mayStore(String? cacheControl) =>
      cacheControl == null || !_noStore.hasMatch(cacheControl);

  /// A URL for debug output, with every query value replaced by `***`: the
  /// query can hold the cart key, an order key, an email address or a
  /// verification key, which mustn't end up in logs.
  static String _redactQuery(Uri url) {
    final text = url.toString();
    final i = text.indexOf('?');
    if (i < 0) return text;
    final hash = text.indexOf('#', i);
    final query = text.substring(i + 1, hash < 0 ? text.length : hash);
    final redacted = query.split('&').map((pair) {
      final eq = pair.indexOf('=');
      return eq < 0 ? pair : '${pair.substring(0, eq)}=***';
    }).join('&');
    return '${text.substring(0, i)}?$redacted';
  }

  /// The REST route of a request URL for error messages: the path from
  /// `/wp-json` on, with no host and no query string (which can hold the
  /// cart key or an order key).
  static String _routePath(Uri url) {
    final path = url.path;
    final i = path.indexOf('/wp-json/');
    return i >= 0 ? path.substring(i + '/wp-json'.length) : path;
  }

  /// Removes the query string from any URL in a transport error message: it
  /// can carry the cart key or API credentials.
  static String _safeErrorMessage(String message) => message.replaceAllMapped(
      RegExp(r"""((?:https?://|/)[^\s?#"'<>()]*)[?#][^\s"'<>(),]*""",
          caseSensitive: false),
      (m) => m.group(1)!);

  /// Clears the ETag cache.
  void clearETagCache() => _etagCache.clear();

  /// Closes the underlying HTTP client.
  void close() => _client.close();
}
