import 'dart:convert';

import '../auth/auth_manager.dart';
import '../cocart_options.dart';
import '../errors/auth_exception.dart';
import '../errors/cocart_exception.dart';
import '../http/http_client.dart';
import '../http/response.dart';
export '../errors/two_factor_auth_required_exception.dart';

/// JWT resource — accessed via `client.jwt()`.
///
/// Handles JWT login, refresh, validate, and auto-refresh logic.
class JwtResource {
  final CoCartHttpClient _http;
  final AuthManager _auth;
  final CoCartOptions _options;
  bool _autoRefresh = false;

  JwtResource(this._http, this._auth, [CoCartOptions? options])
      : _options = options ?? CoCartOptions();

  /// Log in with username and password to acquire JWT tokens (`POST login`,
  /// with the CoCart JWT Authentication plugin).
  ///
  /// If the user has 2FA enabled, throws [TwoFactorAuthRequiredException].
  /// Catch that error, prompt for the code, then call [verifyTwoFactor].
  Future<CoCartResponse> login(String identifier, String password) async {
    final response = await _http.post('login', body: {
      'username': identifier,
      'password': password,
    });
    return _storeTokens(response);
  }

  /// Keeps the tokens a login sends under `extras` (`jwt_token`, `jwt_refresh`).
  CoCartResponse _storeTokens(CoCartResponse response) {
    final token = response.get('extras.jwt_token') as String?;
    if (token == null) {
      throw const AuthException(
          'The login response has no JWT token. '
          'Is the CoCart JWT Authentication plugin active?',
          data: {'code': 'cocart_jwt_missing'});
    }
    _auth.setJwtToken(token);
    final refresh = response.get('extras.jwt_refresh') as String?;
    if (refresh != null) _auth.setRefreshToken(refresh);
    return response;
  }

  /// Complete a Two Factor Authentication login challenge.
  ///
  /// Call this after catching [TwoFactorAuthRequiredException] from [login].
  /// Submits the verification [code] and optional [provider] to acquire JWT tokens.
  Future<CoCartResponse> verifyTwoFactor(
    String identifier,
    String password,
    String code, {
    String? provider,
  }) async {
    final body = <String, dynamic>{
      'username': identifier,
      'password': password,
      '2fa_code': code,
      if (provider != null) '2fa_provider': provider,
    };
    final response = await _http.post('login', body: body);
    return _storeTokens(response);
  }

  /// Log out on the server (`POST logout`), then clear the tokens and cart key.
  Future<void> logout() async {
    try {
      await _http.post('logout');
    } on CoCartException {
      // Continue even if the server call fails.
    }
    await _auth.clearSession();
  }

  /// Get a new access token with the refresh token
  /// (`POST {namespace}/jwt/refresh-token`).
  Future<CoCartResponse> refresh() async {
    final rt = _auth.refreshToken;
    if (rt == null) {
      throw const AuthException('No refresh token available');
    }
    final response = await _http.postRaw('${_options.namespace}/jwt/refresh-token',
        body: {'refresh_token': rt});
    final token = response.get('token') as String?;
    if (token != null) _auth.setJwtToken(token);
    final refresh = response.get('refresh_token') as String?;
    if (refresh != null) _auth.setRefreshToken(refresh);
    return response;
  }

  /// Check the JWT token with the server (`POST {namespace}/jwt/validate-token`).
  /// `false` when the server refuses it.
  Future<bool> validate() async {
    try {
      await _http.postRaw('${_options.namespace}/jwt/validate-token');
      return true;
    } on AuthException {
      return false;
    }
  }

  bool isTokenExpired([int leewaySeconds = 30]) {
    final expiry = getTokenExpiry();
    if (expiry == null) return true;
    return DateTime.now().millisecondsSinceEpoch / 1000 >
        expiry - leewaySeconds;
  }

  int? getTokenExpiry() {
    final token = _auth.jwtToken;
    if (token == null) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return payload['exp'] as int?;
  }

  bool hasTokens() => _auth.jwtToken != null;

  void setAutoRefresh(bool enabled) => _autoRefresh = enabled;

  bool isAutoRefreshEnabled() => _autoRefresh;

  /// Wraps an operation with automatic token refresh on expiry.
  Future<T> withAutoRefresh<T>(
      Future<T> Function() callback) async {
    if (isTokenExpired()) await refresh();
    return callback();
  }

  /// Restores JWT tokens from storage (if stored).
  Future<void> restoreTokensFromStorage() async {
    await _auth.restoreSession();
  }
}
