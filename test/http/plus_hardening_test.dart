import 'dart:async';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/mock_http_client.dart';

/// The client hardening for CoCart Plus 2.0: the rate limit's wait, debug
/// output, the ETag cache, raw request events and error mapping.
void main() {
  late MockHttpClient mock;

  CoCartHttpClient client([CoCartOptions? options]) {
    final opts = options ?? CoCartOptions(maxRetries: 0);
    return CoCartHttpClient(
        'https://store.com', opts, AuthManager(opts, MemoryStorage()), mock);
  }

  setUp(() => mock = MockHttpClient());

  group('client hardening for CoCart Plus 2.0', () {
    test('a 429 reads its wait from RateLimit-Retry-After', () async {
      mock.enqueueJson({
        'code': 'cocart_guest_lookup_rate_limited',
        'message': 'Slow down.',
        'data': {'status': 429},
      }, statusCode: 429, headers: {'RateLimit-Retry-After': '7'});

      try {
        await client().getRaw('cocart/v2/my-account/orders/12',
            queryParams: {'email': 'jane@example.com'});
        fail('Expected a RateLimitException');
      } on RateLimitException catch (e) {
        expect(e.retryAfter, const Duration(seconds: 7));
        expect(e.statusCode, 429);
        expect(e.errorCode, 'cocart_guest_lookup_rate_limited');
      }
    });

    test('a 429 reads its wait from the body without a header', () async {
      mock.enqueueJson({
        'code': 'cocart_rate_limit_exceeded',
        'message': 'Too soon.',
        'data': {'status': 429, 'retry_after': 20},
      }, statusCode: 429);

      try {
        await client().postRaw('cocart/v2/my-account/payment-methods');
        fail('Expected a RateLimitException');
      } on RateLimitException catch (e) {
        expect(e.retryAfter, const Duration(seconds: 20));
      }
    });

    test('still reads Retry-After when that is all a proxy sends', () async {
      mock.enqueueJson({}, statusCode: 429, headers: {'Retry-After': '3'});

      try {
        await client().get('cart');
        fail('Expected a RateLimitException');
      } on RateLimitException catch (e) {
        expect(e.retryAfter, const Duration(seconds: 3));
      }
    });

    test(
        'debug output hides every query value: cart keys, order keys and '
        'emails stay out of logs', () async {
      mock.enqueueJson({});
      mock.enqueueJson({});
      final lines = <String>[];
      final http = client(CoCartOptions(debug: true, maxRetries: 0));

      await runZoned(
        () async {
          await http.get('cart', queryParams: {
            'order_key': 'wc_order_secret',
            'email': 'jane@example.com',
          });
          await http.getRaw('cocart/v2/order-received/12', queryParams: {
            'order_key': 'wc_order_secret',
            'email': 'jane@example.com',
          });
        },
        zoneSpecification: ZoneSpecification(
            print: (self, parent, zone, line) => lines.add(line)),
      );

      final output = lines.join('\n');
      expect(lines, hasLength(2));
      expect(output, contains('order_key=***'));
      expect(output, contains('email=***'));
      expect(output, isNot(contains('wc_order_secret')));
      expect(output, isNot(contains('jane@example.com')));
    });

    test('does not keep a no-store response in the ETag cache', () async {
      for (var i = 0; i < 2; i++) {
        mock.enqueueJson({
          'object': 'order'
        }, headers: {
          'ETag': '"abc"',
          'Cache-Control':
              'no-cache, no-store, must-revalidate, max-age=0, private',
        });
      }
      final http = client();

      await http.getRaw('cocart/v2/order-received/12');
      await http.getRaw('cocart/v2/order-received/12');

      expect(mock.requests[1].headers.containsKey('If-None-Match'), isFalse);
    });

    test('still uses the ETag cache for a response that may be stored',
        () async {
      mock.enqueueJson({'items': <dynamic>[]}, headers: {'ETag': '"abc"'});
      mock.enqueueJson({'items': <dynamic>[]});
      final http = client();

      await http.get('products');
      await http.get('products');

      expect(mock.requests[1].headers['If-None-Match'], '"abc"');
    });

    test(
        'a CoCart Plus request (raw) emits request and response events, with '
        'the response', () async {
      mock.enqueueJson({
        'object': 'order',
        'result': {'code': 'order_placed'},
      });
      final http = client();
      final seen = <String>[];
      Object? code;
      http.on('request', (Map<String, dynamic> e) {
        seen.add('request ${e['method']}');
      });
      http.on('response', (Map<String, dynamic> e) {
        seen.add('response ${e['status']}');
        code = (e['response'] as CoCartResponse).get('result.code');
      });

      await http.postRaw('cocart/v2/checkout', body: {'payment_method': 'cod'});

      expect(seen, ['request POST', 'response 200']);
      expect(code, 'order_placed');
    });

    test('a CoCart Plus error names its route and emits an error event',
        () async {
      mock.enqueueJson({
        'code': 'cocart_order_not_found',
        'message': 'Not found.',
        'data': {'status': 404},
      }, statusCode: 404);
      final http = client();
      final errors = <String>[];
      http.on('error', (Map<String, dynamic> e) {
        errors.add(e['error'] as String);
      });

      try {
        await http.getRaw('cocart/v2/order-received/12',
            queryParams: {'order_key': 'wc_order_secret'});
        fail('Expected a CoCartException');
      } on CoCartException catch (e) {
        expect(e.message,
            'GET /cocart/v2/order-received/12: Not found. [cocart_order_not_found]');
        expect(e.message, isNot(contains('wc_order_secret')));
      }
      expect(errors, hasLength(1));
      expect(
          errors.single,
          contains(
              'GET /cocart/v2/order-received/12: Not found. [cocart_order_not_found]'));
    });

    test('a CoCart Plus request is never sent again after a network failure',
        () async {
      mock.enqueueException(Exception('simulated network error'));
      mock.enqueueJson({});
      final http = client(CoCartOptions(maxRetries: 2));

      await expectLater(
        http.getRaw('cocart/v2/checkout/status',
            queryParams: {'checkout_id': 'chk_0000000000000001'}),
        throwsA(isA<NetworkException>()),
      );
      expect(mock.requests, hasLength(1));
    });

    test('a 409 is the base error, even when its code says "invalid"',
        () async {
      mock.enqueueJson({
        'code': 'cocart_order_invalid_status',
        'message': 'Paid already.',
        'data': {'status': 409},
      }, statusCode: 409);

      try {
        await client().postRaw('cocart/v2/order-received/12/pay');
        fail('Expected a CoCartException');
      } on CoCartException catch (e) {
        expect(e.runtimeType, CoCartException);
        expect(e.statusCode, 409);
        expect(e.errorCode, 'cocart_order_invalid_status');
      }
    });

    test('a 5xx is the base error', () async {
      mock.enqueueJson({
        'code': 'internal_server_error',
        'message': 'Something went wrong.',
      }, statusCode: 500);

      try {
        await client().get('cart');
        fail('Expected a CoCartException');
      } on CoCartException catch (e) {
        expect(e.runtimeType, CoCartException);
        expect(e.statusCode, 500);
      }
    });

    test('400 is the base error and 401 an authentication error', () async {
      mock.enqueueJson({
        'code': 'cocart_field_required',
        'message': 'Missing.',
        'data': {'status': 400},
      }, statusCode: 400);
      mock.enqueueJson({
        'code': 'cocart_rest_authentication_required',
        'message': 'Log in.',
        'data': {'status': 401},
      }, statusCode: 401);
      final http = client();

      await expectLater(
        http.postRaw('cocart/v2/checkout'),
        throwsA(predicate<CoCartException>(
            (e) => e.runtimeType == CoCartException && e.statusCode == 400)),
      );
      await expectLater(
        http.getRaw('cocart/v2/my-account'),
        throwsA(isA<AuthException>()),
      );
    });

    test('reads every field at fault, the first one and the reason from an error',
        () async {
      mock.enqueueJson({
        'code': 'cocart_invalid_address_fields',
        'message': 'Check the address.',
        'data': {
          'status': 400,
          'field': 'billing.postcode',
          'fields': {
            'billing.postcode': 'Enter a valid postcode.',
            'billing.phone': 'Enter a phone number.',
          },
          'reason': 'postcode_format',
        },
      }, statusCode: 400);

      try {
        await client().putRaw('cocart/v2/checkout');
        fail('Expected a CoCartException');
      } on CoCartException catch (e) {
        expect(e.fields, {
          'billing.postcode': 'Enter a valid postcode.',
          'billing.phone': 'Enter a phone number.',
        });
        expect(e.field, 'billing.postcode');
        expect(e.reason, 'postcode_format');
      }
    });

    test('an error without field details gives an empty map and nulls', () {
      const error = CoCartException('Nope', statusCode: 404, data: {
        'code': 'cocart_order_not_found',
        'data': {'status': 404},
      });

      expect(error.fields, isEmpty);
      expect(error.field, isNull);
      expect(error.reason, isNull);
      expect(const CoCartException('Nope').fields, isEmpty);
    });
  });
}
