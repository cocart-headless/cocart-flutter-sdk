import 'dart:convert';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../mocks/mock_http_client.dart';

/// placeOrder() sends a checkout_id, and when no answer comes back it says so
/// with that ID, for getStatus() to tell how the checkout ended.
void main() {
  late MockHttpClient mockClient;
  const order = <String, dynamic>{
    'payment_method': 'cod',
    'billing_address': {'email': 'jane@example.com'},
  };
  const paid = {
    'object': 'order',
    'result': {
      'code': 'order_placed',
      'message': 'Thank you. Your order has been received.',
      'action': null,
      'redirect_url': null,
      'error': null,
    },
    'id': 217,
    'key': 'wc_order_abc',
  };

  CheckoutResource checkout() {
    final options = CoCartOptions();
    return CheckoutResource(CoCartHttpClient('https://example.com', options,
        AuthManager(options, MemoryStorage()), mockClient));
  }

  String? sentCheckoutId(int index) {
    final request = mockClient.requests[index] as http.Request;
    return (jsonDecode(request.body) as Map)['checkout_id'] as String?;
  }

  setUp(() => mockClient = MockHttpClient());

  test('each order is sent with a new random checkout_id', () async {
    mockClient.enqueueJson(paid);
    mockClient.enqueueJson(paid);

    await checkout().placeOrder(order);
    await checkout().placeOrder(order);

    final pattern = RegExp(r'^chk_[0-9a-f]{32}$');
    expect(sentCheckoutId(0), matches(pattern));
    expect(sentCheckoutId(1), matches(pattern));
    expect(sentCheckoutId(0), isNot(sentCheckoutId(1)));
  });

  test('the checkout_id given is sent', () async {
    mockClient.enqueueJson(paid);

    await checkout()
        .placeOrder({...order, 'checkout_id': 'chk_mine_00000000001'});

    expect(sentCheckoutId(0), 'chk_mine_00000000001');
  });

  test('a dropped connection says the outcome is unknown, with the checkout_id',
      () async {
    mockClient.enqueueException(Exception('simulated network error'));

    try {
      await checkout().placeOrder(order);
      fail('The network failure should reach the caller');
    } on CheckoutOutcomeUnknownException catch (e) {
      expect(e.checkoutId, sentCheckoutId(0));
      expect(e.cause, isA<NetworkException>());
    }
    expect(mockClient.requests.length, 1);
  });

  test('a proxy that gave up says the outcome is unknown', () async {
    mockClient.enqueue(const MockResponse(
        statusCode: 504, body: '<html>Gateway Time-out</html>'));

    try {
      await checkout().placeOrder(order);
      fail('The 504 should reach the caller');
    } on CheckoutOutcomeUnknownException catch (e) {
      expect(e.statusCode, 504);
      expect(e.checkoutId, sentCheckoutId(0));
    }
  });

  test(
      'another request still taking payment (409 cocart_payment_in_progress) '
      'says the outcome is unknown', () async {
    mockClient.enqueueJson({
      'code': 'cocart_payment_in_progress',
      'message': 'This order is already being placed.',
      'data': {'status': 409},
    }, statusCode: 409);

    try {
      await checkout().placeOrder(order);
      fail('The 409 should reach the caller');
    } on CheckoutOutcomeUnknownException catch (e) {
      expect(e.statusCode, 409);
      expect(e.errorCode, 'cocart_payment_in_progress');
      expect(e.checkoutId, sentCheckoutId(0));
    }
  });

  test('a checkout_id CoCart Plus would refuse is refused before sending',
      () async {
    try {
      await checkout().placeOrder({...order, 'checkout_id': 'too short'});
      fail('The checkout_id should be refused');
    } on CoCartException catch (e) {
      expect(e, isNot(isA<CheckoutOutcomeUnknownException>()));
      expect(e.errorCode, 'checkout_invalid_checkout_id');
    }
    expect(mockClient.requests, isEmpty);
  });

  test('payForOrder sends the order key in the body, not the URL', () async {
    mockClient.enqueueJson(paid);

    await checkout().payForOrder(217, 'wc_order_abc', {'payment_method': 'cod'});

    final request = mockClient.requests.single as http.Request;
    expect(request.url.queryParameters, isEmpty);
    expect(jsonDecode(request.body),
        {'payment_method': 'cod', 'order_key': 'wc_order_abc'});
  });

  test('a 409 on payForOrder is an ordinary error', () async {
    mockClient.enqueueJson({
      'code': 'cocart_payment_in_progress',
      'message': 'A payment for this order is already being processed.',
      'data': {'status': 409},
    }, statusCode: 409);

    try {
      await checkout().payForOrder(217, 'wc_order_abc', {'payment_method': 'cod'});
      fail('The 409 should reach the caller');
    } on CoCartException catch (e) {
      expect(e, isNot(isA<CheckoutOutcomeUnknownException>()));
      expect(e.errorCode, 'cocart_payment_in_progress');
    }
  });

  test('printing a result shows neither the client secret nor the order key',
      () async {
    mockClient.enqueueJson({
      'object': 'order',
      'result': {
        'code': 'action_required',
        'message': 'Confirm the payment to finish your order.',
        'action': {
          'type': 'stripe_confirm_payment',
          'data': {
            'client_secret': 'pi_123_secret_456',
            'intent_type': 'payment_intent',
          },
        },
        'redirect_url':
            'https://shop.example.com/checkout/order-received/217/?key=wc_order_abc',
        'error': null,
      },
      'id': 217,
      'number': '217',
      'key': 'wc_order_abc',
      'status': {'code': 'pending', 'label': 'Pending payment'},
    });

    final result = await checkout().placeOrder(order);

    expect(result.needsConfirmation, isTrue);
    expect(result.clientSecret, 'pi_123_secret_456');
    expect(result.orderKey, 'wc_order_abc');
    final printed = result.toString();
    expect(printed, contains('action_required'));
    expect(printed, contains('217'));
    expect(printed, isNot(contains('pi_123_secret_456')));
    expect(printed, isNot(contains('wc_order_abc')));
  });

  test('an error the store answered with is kept', () async {
    mockClient.enqueueJson({
      'code': 'cocart_cant_checkout_empty_cart',
      'message': 'Cannot checkout with empty cart.',
      'data': {'status': 400},
    }, statusCode: 400);

    try {
      await checkout().placeOrder(order);
      fail('The error should reach the caller');
    } on CoCartException catch (e) {
      expect(e, isNot(isA<CheckoutOutcomeUnknownException>()));
      expect(e.errorCode, 'cocart_cant_checkout_empty_cart');
    }
  });
}
