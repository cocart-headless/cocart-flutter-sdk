import '../http/http_client.dart';
import '../http/response.dart';

/// Sessions resource — accessed via `client.sessions()`.
///
/// Requires admin/consumer key authentication. The list is `sessions`; a
/// single session is `session/{session_key}`.
class SessionsResource {
  final CoCartHttpClient _http;

  SessionsResource(this._http);

  /// All cart sessions. The body is a list: read it with [CoCartResponse.toList].
  Future<CoCartResponse> all([Map<String, String>? params]) =>
      _http.get('sessions', queryParams: params);

  /// A single cart session.
  Future<CoCartResponse> get(String sessionKey) =>
      _http.get('session/$sessionKey');

  /// The items in a cart session.
  Future<CoCartResponse> getItems(String sessionKey) =>
      _http.get('session/$sessionKey/items');

  /// Delete a cart session.
  Future<CoCartResponse> delete(String sessionKey) =>
      _http.delete('session/$sessionKey');
}
