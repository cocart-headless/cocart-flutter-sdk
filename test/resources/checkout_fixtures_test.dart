import 'dart:convert';
import 'dart:io';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../mocks/mock_http_client.dart';

/// Replays the shared checkout fixtures (test/fixtures/checkout, copied from
/// cocart-js's packages/checkout/tests/fixtures): the same request/response
/// data every CoCart SDK runs, so all of them are tested the same way.
void main() {
  final files = Directory('test/fixtures/checkout')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('every shared fixture is here', () => expect(files, hasLength(63)));

  group('checkout fixtures', () {
    for (final file in files) {
      final fixture =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      test(fixture['name'] as String, () => run(fixture));
    }
  });
}

Future<void> run(Map<String, dynamic> fixture) async {
  final mock = MockHttpClient();
  final exchanges = fixture['exchanges'] as List;
  for (final exchange in exchanges) {
    final response = exchange['response'] as Map<String, dynamic>;
    mock.enqueue(MockResponse(
      statusCode: response['status'] as int,
      body: jsonEncode(response['body']),
    ));
  }

  final options = CoCartOptions(maxRetries: 0);
  final client = CoCartHttpClient('https://store.example.com', options,
      AuthManager(options, MemoryStorage()), mock);

  Object? outcome;
  CoCartException? error;
  try {
    outcome = await call(client, fixture['call'] as Map<String, dynamic>);
  } on CoCartException catch (e) {
    error = e;
  }

  final seen = [
    for (final request in mock.requests)
      {
        'method': request.method,
        'path': request.url.path.replaceFirst('/wp-json/', ''),
        'query': request.url.queryParameters,
        'body': body(request),
      },
  ];
  expect(seen, exchanges.map((e) => e['request']).toList(), reason: 'requests');

  final expected = fixture['expect'] as Map<String, dynamic>;
  if (expected['error'] case {'code': final code}) {
    expect(error?.errorCode, code, reason: 'error');
    // The checkout-outcome-unknown error carries the checkout_id to ask
    // getStatus() about.
    if (expected['error'] case {'checkoutId': final String checkoutId}) {
      expect(error, isA<CheckoutOutcomeUnknownException>(), reason: 'error');
      expect((error as CheckoutOutcomeUnknownException).checkoutId,
          checkoutId,
          reason: 'checkoutId');
    }
    return;
  }
  if (error != null) throw error;

  if (expected['result'] case final Map<String, dynamic> wanted) {
    final result = outcome as CheckoutResult;
    for (final MapEntry(:key, :value) in wanted.entries) {
      expect(field(result, key), value, reason: key);
    }
  }
  if (expected.containsKey('value') && outcome is CheckoutStatus) {
    expect(
      {
        'checkoutId': outcome.checkoutId,
        'code': outcome.code,
        'message': outcome.message,
        'orderId': outcome.orderId,
        'orderKey': outcome.orderKey,
        'orderNumber': outcome.orderNumber,
        'orderStatus': outcome.orderStatus,
      },
      expected['value'],
      reason: 'value',
    );
  } else if (expected.containsKey('value')) {
    final cards = [
      for (final card in outcome as List<SavedPaymentMethod>)
        {
          'id': card.id,
          'gatewayId': card.gatewayId,
          'label': card.label,
          'type': card.type,
          'expires': card.expires,
          'isDefault': card.isDefault,
          'supportsSubscriptions': card.supportsSubscriptions,
        },
    ];
    expect(cards, expected['value'], reason: 'value');
  }
  if (expected.containsKey('responseBody')) {
    final response = outcome is CheckoutResult
        ? outcome.response
        : outcome as CoCartResponse;
    expect(jsonDecode(response.toJson()), expected['responseBody'],
        reason: 'responseBody');
  }
}

Object? body(http.BaseRequest request) {
  final text = request is http.Request ? request.body : '';
  return text.isEmpty ? null : jsonDecode(text);
}

Future<Object> call(CoCartHttpClient http, Map<String, dynamic> call) async {
  final args = call['args'] as List;
  Map<String, dynamic> obj(int i) =>
      i < args.length ? args[i] as Map<String, dynamic> : {};

  if (call['target'] == 'account') {
    final account = AccountResource(http);
    return switch (call['method']) {
      'updateSubscriptionPaymentMethod' =>
        account.updateSubscriptionPaymentMethod(args[0] as int, obj(1)),
      'getPaymentMethods' => account.getPaymentMethods(),
      'addPaymentMethod' => account.addPaymentMethod(obj(0)),
      'deletePaymentMethod' => account.deletePaymentMethod(args[0] as int),
      'setDefaultPaymentMethod' =>
        account.setDefaultPaymentMethod(args[0] as int),
      final method => throw StateError('unknown account method $method'),
    };
  }

  final checkout = CheckoutResource(http);
  return switch (call['method']) {
    'getCheckout' => checkout.get(
        currency: obj(0)['currency'] as String?,
        formatted: obj(0)['formatted'] as bool?,
        thumb: obj(0)['thumb'] as bool?),
    'updateCheckout' => checkout.update(obj(0)),
    'placeOrder' => checkout.placeOrder(obj(0)),
    'getCheckoutConfig' => checkout.getConfig(),
    'getCheckoutStatus' => checkout.getStatus(args[0] as String),
    'getPaymentMethods' => checkout.getPaymentMethods(),
    'getSavedPaymentMethods' => checkout.getSavedPaymentMethods(
        gateway: args.isEmpty ? null : args[0] as String),
    'searchAddresses' => checkout.searchAddresses(obj(0)['query'] as String,
        country: obj(0)['country'] as String?,
        type: obj(0)['type'] as String?,
        provider: obj(0)['provider'] as String?),
    'getAddressDetails' => checkout.getAddressDetails(
        obj(0)['address_id'] as String,
        provider: obj(0)['provider'] as String),
    'getOrderReceived' =>
      checkout.getOrderReceived(args[0] as int, args[1] as String),
    'payForOrder' =>
      checkout.payForOrder(args[0] as int, args[1] as String, obj(2)),
    'confirmReturn' => checkout.confirmReturn(args[0] as String,
        orderId: obj(1)['orderId'] as int?,
        orderKey: obj(1)['orderKey'] as String?),
    final method => throw StateError('unknown method $method'),
  };
}

Object? field(CheckoutResult result, String key) => switch (key) {
      'code' => result.code,
      'object' => result.object,
      'isComplete' => result.isComplete,
      'needsConfirmation' => result.needsConfirmation,
      'needsRedirect' => result.needsRedirect,
      'isAwaitingPayment' => result.isAwaitingPayment,
      'isPending' => result.isPending,
      'isFailed' => result.isFailed,
      'orderId' => result.orderId,
      'orderKey' => result.orderKey,
      'orderNumber' => result.orderNumber,
      'orderStatus' => result.orderStatus,
      'subscriptionId' => result.subscriptionId,
      'paymentMethodId' => result.paymentMethodId,
      'redirectUrl' => result.redirectUrl,
      'clientSecret' => result.clientSecret,
      'intentType' => result.intentType,
      'paymentMethodType' => result.paymentMethodType,
      'message' => result.message,
      'errorCode' => result.errorCode,
      'gatewayErrorCode' => result.gatewayErrorCode,
      'gatewayMessage' => result.gatewayMessage,
      'actionType' => result.actionType,
      'actionData' => result.actionData,
      _ => throw StateError('unknown result key $key'),
    };
