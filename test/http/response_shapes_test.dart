import 'dart:convert';
import 'dart:io';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/mock_http_client.dart';

CoCartResponse response(String json,
        [Map<String, String> headers = const {}]) =>
    CoCartResponse(jsonDecode(json), headers, 200);

CoCartResponse recordedCart() =>
    response(File('test/fixtures/cart.json').readAsStringSync());

/// Reading responses in the shapes CoCart Starter 5 sends (recorded in test/fixtures).
void main() {
  group('response shapes', () {
    test('getShippingMethods lists the packages from shipping.packages', () {
      final packages = recordedCart().getShippingMethods();
      expect(packages, hasLength(1));
      expect(packages.first['package_name'], 'Shipment');
      expect(
          (packages.first['rates'] as Map).containsKey('flat_rate:1'), isTrue);
    });

    test('getShipping returns the whole field', () {
      final shipping = recordedCart().getShipping()!;
      expect(shipping['has_calculated_shipping'], isTrue);
      expect((shipping['packages'] as Map).containsKey('default'), isTrue);
    });

    test('getShippingMethods accepts a list and is empty without shipping', () {
      expect(
          response('{"shipping":[{"package_name":"A"}]}').getShippingMethods(),
          hasLength(1));
      expect(response('{"items":[]}').getShippingMethods(), isEmpty);
      expect(response('{"items":[]}').getShipping(), isNull);
    });

    test('getShippingMethods keeps the package order', () {
      final r = response(
          '{"shipping":{"packages":{"vendor_9":{"package_name":"B"},"vendor_2":{"package_name":"A"}}}}');
      expect(r.getShippingMethods().map((p) => p['package_name']), ['B', 'A']);
    });

    test('getFees lists fees keyed by fee ID', () {
      final r = response(
          '{"fees":{"handling":{"name":"Handling","fee":"150"},"gift-wrap":{"name":"Gift wrap","fee":"500"}}}');
      expect(r.getFees(), [
        {'name': 'Handling', 'fee': '150'},
        {'name': 'Gift wrap', 'fee': '500'},
      ]);
      expect(response('{"fees":[]}').getFees(), isEmpty);
      expect(recordedCart().getFees(), isEmpty);
    });

    test('getNotices returns notices keyed by type', () {
      final r = response(
          '{"notices":{"success":["Item added"],"notice":["Quantity reduced"]}}');
      expect(r.getNotices(), {
        'success': ['Item added'],
        'notice': ['Quantity reduced'],
      });
      // CoCart Starter 5 sends {}, CoCart 4.x [].
      expect(recordedCart().getNotices(), isEmpty);
      expect(response('{"notices":[]}').getNotices(), isEmpty);
    });

    test('getExtensions', () {
      expect(
          response('{"extensions":{"recurring_totals":[{"item_key":"abc"}]}}')
              .getExtensions()['recurring_totals'],
          hasLength(1));
      expect(response('{"extensions":[]}').getExtensions(), isEmpty);
      expect(recordedCart().getExtensions(), isEmpty);
    });

    test('getItemCount reads item_count', () {
      expect(recordedCart().getItemCount(), 2);
    });

    test('getRateLimit reads the headers ignoring their case', () {
      final r = response('{}', {
        'RateLimit-Limit': '25',
        'ratelimit-remaining': '24',
        'RATELIMIT-RESET': '1791108883',
      });
      expect(r.getRateLimit(),
          const RateLimitInfo(limit: 25, remaining: 24, reset: 1791108883));
      expect(response('{}').getRateLimit(), const RateLimitInfo());
      expect(
          response('{}', {'RateLimit-Retry-After': '30'})
              .getRateLimit()
              .retryAfter,
          30);
      expect(r.getHeader('RateLimit-Limit'), '25');
    });

    test('a list body (categories) is kept', () async {
      final mock = MockHttpClient();
      mock.enqueue(MockResponse(
          body: File('test/fixtures/categories.json').readAsStringSync()));
      final options = CoCartOptions();
      final products = ProductsResource(
          CoCartHttpClient('https://example.com', options,
              AuthManager(options, MemoryStorage()), mock),
          options);

      final r = await products.categories();
      expect(r.toList(), isNotEmpty);
      expect(r.get('0.name'), 'Accessories');
      expect(r.toObject(), isEmpty);
    });
  });

  group('expired cart key', () {
    late MockHttpClient mock;
    late MemoryStorage storage;
    final invalidCart = MockResponse(
        statusCode: 404,
        body: jsonEncode({
          'code': 'cocart_invalid_cart',
          'message': 'Cart is not valid.',
          'data': {'status': 404},
        }));

    Future<CartResource> cart([CoCartOptions? options]) async {
      final opts = options ?? CoCartOptions();
      final auth = AuthManager(opts, storage);
      await auth.restoreSession();
      return CartResource(
          CoCartHttpClient('https://example.com', opts, auth, mock), opts);
    }

    setUp(() async {
      mock = MockHttpClient();
      storage = MemoryStorage();
      await storage.write('cocart_cart_key', 't_expired');
    });

    test('forgets the stored key and retries once as a new guest', () async {
      mock.enqueue(invalidCart);
      mock.enqueueJson({'cart_key': 't_fresh', 'items': []},
          headers: {'cart-key': 't_fresh'});
      await (await cart()).get();

      expect(mock.requests, hasLength(2));
      expect(mock.requests[0].url.queryParameters['cart_key'], 't_expired');
      expect(mock.requests[1].url.queryParameters.containsKey('cart_key'),
          isFalse);
      expect(mock.requests[1].headers['Cart-Key'], isNull);
      expect(await storage.read('cocart_cart_key'), 't_fresh');
    });

    test('retries only once', () async {
      mock.enqueue(invalidCart);
      mock.enqueue(invalidCart);
      await expectLater(
          (await cart()).get(),
          throwsA(predicate<CoCartException>(
              (e) => e.errorCode == 'cocart_invalid_cart')));
      expect(mock.requests, hasLength(2));
    });

    test('does not retry when logged in', () async {
      mock.enqueue(invalidCart);
      await expectLater(
          (await cart(CoCartOptions(username: 'user', password: 'pass'))).get(),
          throwsA(isA<CoCartException>()));
      expect(mock.requests, hasLength(1));
      expect(await storage.read('cocart_cart_key'), 't_expired');
    });

    test('leaves other errors alone', () async {
      mock.enqueueJson(
          {'code': 'cocart_item_not_in_cart', 'message': 'Item not in cart.'},
          statusCode: 404);
      await expectLater(
          (await cart()).getItem('abc'), throwsA(isA<CoCartException>()));
      expect(mock.requests, hasLength(1));
      expect(await storage.read('cocart_cart_key'), 't_expired');
    });
  });

  group('errors', () {
    test('getCart returns the cart sent with cocart_item_not_in_cart',
        () async {
      final mock = MockHttpClient();
      mock.enqueueJson({
        'code': 'cocart_item_not_in_cart',
        'message': 'Item specified does not exist in cart.',
        'data': {
          'status': 404,
          'cart': {
            'items': [
              {'item_key': 'def'},
            ],
            'item_count': 1,
          },
        },
      }, statusCode: 404);
      final options = CoCartOptions();
      final cart = CartResource(
          CoCartHttpClient('https://example.com', options,
              AuthManager(options, MemoryStorage()), mock),
          options);
      try {
        await cart.updateItem('abc', 2);
        fail('Expected a CoCartException');
      } on CoCartException catch (e) {
        expect(e.errorCode, 'cocart_item_not_in_cart');
        expect(e.getCart()!['item_count'], 1);
      }
      expect(
          const CoCartException('Nope', data: {
            'data': {'status': 404}
          }).getCart(),
          isNull);
      expect(const CoCartException('Nope').getCart(), isNull);
    });

    test('connection errors keep the cart key out', () async {
      final mock = MockHttpClient();
      final url =
          'https://example.com/wp-json/cocart/v2/cart?cart_key=t_secret_cart_key';
      mock.enqueueException(
          ClientExceptionStub('Connection refused, uri=$url'));
      final options =
          CoCartOptions(cartKey: 't_secret_cart_key', maxRetries: 0);
      final cart = CartResource(
          CoCartHttpClient('https://example.com', options,
              AuthManager(options, MemoryStorage()), mock),
          options);
      try {
        await cart.get();
        fail('Expected a NetworkException');
      } on CoCartException catch (e) {
        expect(e.message, isNot(contains('t_secret_cart_key')));
        expect(
            e.message, contains('https://example.com/wp-json/cocart/v2/cart'));
      }
    });
  });
}

/// An error whose message names the URL, like the http package's ClientException.
class ClientExceptionStub implements Exception {
  final String message;
  ClientExceptionStub(this.message);

  @override
  String toString() => 'ClientException: $message';
}
