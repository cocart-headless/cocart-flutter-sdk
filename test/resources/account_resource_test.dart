import 'dart:convert';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../mocks/mock_http_client.dart';

AccountResource makeResource(MockHttpClient mockClient) {
  final options = CoCartOptions();
  final auth = AuthManager(options, MemoryStorage());
  final httpClient =
      CoCartHttpClient('https://example.com', options, auth, mockClient);
  return AccountResource(httpClient);
}

void main() {
  group('AccountResource', () {
    late MockHttpClient mockClient;

    setUp(() {
      mockClient = MockHttpClient();
    });

    // --- getProfile ---

    test('getProfile sends GET to cocart/v2/my-account', () async {
      mockClient.enqueueJson({'user': <String, dynamic>{}});

      final resource = makeResource(mockClient);
      await resource.getProfile();

      final request = mockClient.requests.first;
      expect(request.method, 'GET');
      expect(request.url.toString(), contains('cocart/v2/my-account'));
    });

    // --- updateProfile ---

    test('updateProfile sends POST to cocart/v2/my-account', () async {
      mockClient.enqueueJson({'user': <String, dynamic>{}});

      final resource = makeResource(mockClient);
      await resource.updateProfile({'account_email': 'new@example.com'});

      final request = mockClient.requests.first;
      expect(request.method, 'POST');
      expect(request.url.toString(), contains('cocart/v2/my-account'));
    });

    // --- changePassword ---

    test('changePassword posts only the password fields, in one request',
        () async {
      mockClient.enqueueJson({'object': 'customer'});

      final resource = makeResource(mockClient);
      await resource.changePassword(
          current: 'old-password',
          password: 'new-password',
          confirm: 'new-password');

      expect(mockClient.requests, hasLength(1));
      final request = mockClient.requests.single as http.Request;
      expect(request.method, 'POST');
      expect(request.url.path, '/wp-json/cocart/v2/my-account');
      expect(jsonDecode(request.body), {
        'password_current': 'old-password',
        'password_1': 'new-password',
        'password_2': 'new-password',
      });
    });

    // --- formatted / meta_keys ---

    test('getProfile sends no query without options', () async {
      mockClient.enqueueJson({'object': 'customer'});

      await makeResource(mockClient).getProfile();

      expect(mockClient.requests.single.url.hasQuery, isFalse);
    });

    test('document reads send formatted and comma-joined meta_keys',
        () async {
      for (var i = 0; i < 4; i++) {
        mockClient.enqueueJson(<String, dynamic>{});
      }

      final resource = makeResource(mockClient);
      await resource.getProfile(formatted: true, metaKeys: ['vip']);
      await resource.getOrder(42,
          formatted: false, metaKeys: ['gift_message', '_configuration']);
      await resource.getGuestOrder(42, 'jane@example.com', formatted: true);
      await resource.getSubscription(9, metaKeys: ['note']);

      final queries =
          mockClient.requests.map((r) => r.url.queryParameters).toList();
      expect(queries, [
        {'formatted': 'true', 'meta_keys': 'vip'},
        {'formatted': 'false', 'meta_keys': 'gift_message,_configuration'},
        {'formatted': 'true', 'email': 'jane@example.com'},
        {'meta_keys': 'note'},
      ]);
    });

    // --- getOrders ---

    test('getOrders sends no query without params', () async {
      mockClient.enqueueJson({'orders': <dynamic>[]});

      await makeResource(mockClient).getOrders();

      final url = mockClient.requests.single.url;
      expect(url.path, '/wp-json/cocart/v2/my-account/orders');
      expect(url.hasQuery, isFalse);
    });

    test(
        'getOrders sends the filters, joining a list of statuses and meta keys '
        'with commas', () async {
      mockClient.enqueueJson({'orders': <dynamic>[]});

      await makeResource(mockClient).getOrders({
        'page': 2,
        'per_page': 20,
        'order': 'ASC',
        'status': ['processing', 'on-hold'],
        'after': '2026-01-01T00:00:00',
        'before': '2026-12-31T23:59:59',
        'subscription_order_type': 'renewal',
        'formatted': true,
        'meta_keys': ['gift_message', '_configuration'],
      });

      expect(mockClient.requests.single.url.queryParameters, {
        'page': '2',
        'per_page': '20',
        'order': 'ASC',
        'status': 'processing,on-hold',
        'after': '2026-01-01T00:00:00',
        'before': '2026-12-31T23:59:59',
        'subscription_order_type': 'renewal',
        'formatted': 'true',
        'meta_keys': 'gift_message,_configuration',
      });
    });

    test('getSubscriptions joins a list of statuses with commas', () async {
      mockClient.enqueueJson({'subscriptions': <dynamic>[]});

      await makeResource(mockClient).getSubscriptions({
        'page': 2,
        'status': ['active', 'on-hold'],
      });

      final url = mockClient.requests.single.url;
      expect(url.path, '/wp-json/cocart/v2/my-account/subscriptions');
      expect(url.queryParameters, {'page': '2', 'status': 'active,on-hold'});
    });

    test('getOrders sends GET to orders route with params', () async {
      mockClient.enqueueJson({'orders': <dynamic>[]});

      final resource = makeResource(mockClient);
      await resource.getOrders({'per_page': '5'});

      final request = mockClient.requests.first;
      expect(request.method, 'GET');
      expect(request.url.toString(), contains('my-account/orders'));
      expect(request.url.toString(), contains('per_page=5'));
    });

    // --- getOrder ---

    test('getOrder sends correct path', () async {
      mockClient.enqueueJson({'order_id': 42});

      final resource = makeResource(mockClient);
      await resource.getOrder(42);

      expect(mockClient.requests.first.url.toString(),
          contains('my-account/orders/42'));
    });

    // --- getGuestOrder ---

    test('getGuestOrder includes email query param', () async {
      mockClient.enqueueJson({'order_id': 7});

      final resource = makeResource(mockClient);
      await resource.getGuestOrder(7, 'guest@example.com');

      final url = mockClient.requests.first.url.toString();
      expect(url, contains('orders/7'));
      expect(url, contains('email='));
    });

    // --- getOrderDownloads ---

    test('getOrderDownloads calls GET my-account/orders/{id}/downloads',
        () async {
      mockClient.enqueue(MockResponse(
        body: jsonEncode([
          {'id': 'abc', 'name': 'Guide'},
        ]),
      ));

      final resource = makeResource(mockClient);
      final response = await resource.getOrderDownloads(3);

      final url = mockClient.requests.single.url;
      expect(url.path, '/wp-json/cocart/v2/my-account/orders/3/downloads');
      expect(url.hasQuery, isFalse);
      expect(response.toList(), [
        {'id': 'abc', 'name': 'Guide'},
      ]);
      expect(response.get('0.name'), 'Guide');
    });

    // --- getGuestOrderDownloads ---

    test('getGuestOrderDownloads sends the billing email to the same route',
        () async {
      mockClient.enqueue(const MockResponse(body: '[]'));

      final resource = makeResource(mockClient);
      final response = await resource.getGuestOrderDownloads(3, 'g@x.com');

      final url = mockClient.requests.single.url;
      expect(url.path, '/wp-json/cocart/v2/my-account/orders/3/downloads');
      expect(url.queryParameters, {'email': 'g@x.com'});
      expect(response.toList(), isEmpty);
    });

    // --- updateSubscriptionPaymentMethod ---

    test('updateSubscriptionPaymentMethod reads the result from the response',
        () async {
      mockClient.enqueueJson({
        'object': 'subscription',
        'result': {
          'code': 'payment_method_changed',
          'message':
              'Your subscription will now be paid with Visa ending in 4242.',
          'action': null,
          'redirect_url': null,
          'error': null,
        },
        'id': 512,
        'status': {'code': 'active', 'label': 'Active'},
      });

      final resource = makeResource(mockClient);
      final result = await resource.updateSubscriptionPaymentMethod(
          512, {'payment_method': 'stripe', 'token_id': 7});

      final request = mockClient.requests.single as http.Request;
      expect(request.url.path,
          '/wp-json/cocart/v2/my-account/subscriptions/512/payment-method');
      expect(jsonDecode(request.body),
          {'payment_method': 'stripe', 'token_id': 7});
      expect(result.code, 'payment_method_changed');
      expect(result.isComplete, isTrue);
      expect(result.object, 'subscription');
      expect(result.subscriptionId, 512);
      expect(result.orderId, isNull);
    });

    // --- getDownloads ---

    test('getDownloads calls correct path', () async {
      mockClient.enqueue(MockResponse(
        body: jsonEncode([
          {'id': 'abc', 'name': 'Guide'},
        ]),
      ));

      final resource = makeResource(mockClient);
      final response = await resource.getDownloads();

      expect(mockClient.requests.first.url.toString(),
          contains('my-account/downloads'));
      expect(response.get('0.id'), 'abc');
    });

    // --- getReviews ---

    test('getReviews calls correct path', () async {
      mockClient.enqueueJson(<String, dynamic>{});

      final resource = makeResource(mockClient);
      await resource.getReviews();

      expect(mockClient.requests.first.url.path,
          '/wp-json/cocart/v2/products/reviews/mine');
    });

    // --- rest_no_route ---

    test('rest_no_route becomes plugin_required error', () async {
      mockClient.enqueue(MockResponse(
        statusCode: 404,
        body: jsonEncode({
          'code': 'rest_no_route',
          'message': 'No route found.',
          'data': {'status': 404},
        }),
      ));

      final resource = makeResource(mockClient);
      await expectLater(
        resource.getProfile(),
        throwsA(predicate<CoCartException>(
            (e) => e.statusCode == 404 && e.message.contains('plugin'))),
      );
    });
  });
}
