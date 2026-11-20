import 'dart:convert';

import 'package:cocart/cocart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../mocks/mock_http_client.dart';

/// Every method's route, checked against the CoCart Starter 5 and CoCart
/// Plus 2.0 routes.
void main() {
  late MockHttpClient mock;

  CoCartHttpClient httpFor(CoCartOptions options) => CoCartHttpClient(
      'https://example.com',
      options,
      AuthManager(options, MemoryStorage()),
      mock);

  String call(http.BaseRequest r) =>
      '${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}';

  List<String> calls() => mock.requests.map(call).toList();

  Map<String, dynamic> bodyOf(http.BaseRequest r) =>
      jsonDecode((r as http.Request).body) as Map<String, dynamic>;

  /// Answers every request with `{}` (or the queued bodies first).
  void answerAll(int count) {
    for (var i = 0; i < count; i++) {
      mock.enqueueJson({});
    }
  }

  setUp(() => mock = MockHttpClient());

  group('cart', () {
    test('routes', () async {
      answerAll(13);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      await cart.restoreItem('abc');
      await cart.getRemovedItems();
      await cart.getCustomer();
      await cart.getShippingMethods();
      await cart.getCrossSells();
      await cart.getCoupons();
      await cart.getFees();
      await cart.checkCoupons();
      await cart.checkCoupons(email: 'jane+vip@example.com');
      await cart.removeCoupons();
      await cart.removeFees();
      await cart.getMini();
      await cart.removeAllItems();

      expect(calls(), [
        'PUT /wp-json/cocart/v2/cart/item/abc',
        'GET /wp-json/cocart/v2/cart?_fields=removed_items',
        'GET /wp-json/cocart/v2/cart?_fields=customer',
        'GET /wp-json/cocart/v2/cart?_fields=shipping',
        'GET /wp-json/cocart/v2/cart?_fields=cross_sells',
        'GET /wp-json/cocart/v2/cart?_fields=coupons',
        'GET /wp-json/cocart/v2/cart?_fields=fees',
        'GET /wp-json/cocart/v2/cart/coupons/validate',
        'GET /wp-json/cocart/v2/cart/coupons/validate?email=jane%2Bvip%40example.com',
        'DELETE /wp-json/cocart/v2/cart/coupons',
        'POST /wp-json/cocart/v2/cart/remove-fees',
        'GET /wp-json/cocart/v2/cart/mini',
        'DELETE /wp-json/cocart/v2/cart/items',
      ]);
    });

    test('applyCoupon sends code to apply-coupon', () async {
      answerAll(2);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      await cart.applyCoupon('SAVE10');
      expect(call(mock.requests.last),
          'POST /wp-json/cocart/v2/cart/apply-coupon');
      expect(bodyOf(mock.requests.last), {'code': 'SAVE10'});

      await cart.applyCoupon('VIP', email: 'jane@example.com');
      expect(bodyOf(mock.requests.last),
          {'code': 'VIP', 'email': 'jane@example.com'});
    });

    test('removeCoupon encodes the code', () async {
      answerAll(4);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      for (final code in ['summer sale', '10%off', 'a#b?c', 'café']) {
        await cart.removeCoupon(code);
      }
      expect(calls(), [
        'DELETE /wp-json/cocart/v2/cart/coupons/summer%20sale',
        'DELETE /wp-json/cocart/v2/cart/coupons/10%25off',
        'DELETE /wp-json/cocart/v2/cart/coupons/a%23b%3Fc',
        'DELETE /wp-json/cocart/v2/cart/coupons/caf%C3%A9',
      ]);
    });

    test('addFee sends the amount as a string to add-fee', () async {
      answerAll(2);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      await cart.addFee('Rush', 5.99, true);
      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/cart/add-fee');
      expect(bodyOf(mock.requests.last),
          {'name': 'Rush', 'amount': '5.99', 'taxable': true});

      await cart.addFee('Gift wrap', 2.5, true, 'reduced-rate');
      expect(bodyOf(mock.requests.last)['tax_class'], 'reduced-rate');
    });

    test('changePlan posts update-item-schema', () async {
      answerAll(1);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      await cart.changePlan('abc123', '0');
      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/cart/update');
      expect(bodyOf(mock.requests.last), {
        'namespace': 'update-item-schema',
        'item_key': 'abc123',
        'convert_to_sub': '0'
      });
      expect(() => cart.changePlan('', '0'), throwsA(isA<ValidationError>()));
    });

    test('addItem sends plugin choices', () async {
      answerAll(1);
      final options = CoCartOptions();
      final cart = CartResource(httpFor(options), options);
      await cart.addItem(306, 1, {
        'convert_to_sub': '1_month',
        'recipient_email': 'friend@example.com'
      });
      final body = bodyOf(mock.requests.last);
      expect(body['convert_to_sub'], '1_month');
      expect(body['recipient_email'], 'friend@example.com');
    });
  });

  group('products', () {
    test('routes', () async {
      answerAll(25);
      final options = CoCartOptions();
      final products = ProductsResource(httpFor(options), options);
      await products.findBySlug('blue-hoodie');
      await products.byCategory('hoodies');
      await products.byTag('sale');
      await products.variations(134);
      await products.variation(134, 157);
      await products.categories({'per_page': '50'});
      await products.category(20);
      await products.tags();
      await products.tag(8);
      await products.attributes();
      await products.attribute(1);
      await products.attributeTerms(1);
      await products.attributeTerm(1, 5);
      await products.attributeBySlug('color');
      await products.attributeTermsBySlug('color');
      await products.attributeTermBySlug('color', 'blue');
      await products.brands();
      await products.brand(5);
      await products.byBrand('nike');
      await products.reviews();
      await products.productReviews(154);
      await products.myReviews();
      await products
          .createReview({'product_id': 42, 'review': 'Great', 'rating': 5});
      await products.seo(154);
      await products.seoBySlug('beanie');

      const base = '/wp-json/cocart/v2/products';
      expect(calls(), [
        'GET $base/blue-hoodie',
        'GET $base?category=hoodies',
        'GET $base?tag=sale',
        'GET $base/134/variations',
        'GET $base/134/variations/157',
        'GET $base/categories?per_page=50',
        'GET $base/categories/20',
        'GET $base/tags',
        'GET $base/tags/8',
        'GET $base/attributes',
        'GET $base/attributes/1',
        'GET $base/attributes/1/terms',
        'GET $base/attributes/1/terms/5',
        'GET $base/attributes/color',
        'GET $base/attributes/color/terms',
        'GET $base/attributes/color/terms/blue',
        'GET $base/brands',
        'GET $base/brands/5',
        'GET $base?brand=nike',
        'GET $base/reviews',
        'GET $base/reviews?product=154',
        'GET $base/reviews/mine',
        'POST $base/reviews',
        'GET $base/154/seo',
        'GET $base/beanie/seo',
      ]);
    });

    test('listing shortcuts add their filter', () async {
      answerAll(7);
      final options = CoCartOptions();
      final products = ProductsResource(httpFor(options), options);
      await products.search('hoodie', {'per_page': '4'});
      await products.featured();
      await products.onSale();
      await products.byPriceRange(minPrice: '10', maxPrice: '50');
      await products.sortBy(ProductOrderBy.priceDesc, SortOrder.desc);
      await products.byStockStatus(StockStatus.inStock);
      await products.paginate(2, 12);

      const base = '/wp-json/cocart/v2/products';
      expect(calls(), [
        'GET $base?per_page=4&search=hoodie',
        'GET $base?featured=true',
        'GET $base?on_sale=true',
        'GET $base?min_price=10&max_price=50',
        'GET $base?orderby=price_desc&order=desc',
        'GET $base?stock_status=instock',
        'GET $base?page=2&per_page=12',
      ]);
    });

    test('Starter-only methods throw in legacy mode before any request', () {
      final options = CoCartOptions(mainPlugin: 'legacy');
      final products = ProductsResource(httpFor(options), options);
      final starterOnly = <Future<CoCartResponse> Function()>[
        () => products.findBySlug('x'),
        () => products.variation(1, 2),
        () => products.category(1),
        () => products.tag(1),
        () => products.attributeBySlug('color'),
        () => products.attributeTermsBySlug('color'),
        () => products.attributeTermBySlug('color', 'blue'),
        () => products.brands(),
        () => products.brand(1),
        () => products.byBrand('nike'),
        () => products.myReviews(),
      ];
      for (final call in starterOnly) {
        expect(call, throwsA(isA<VersionError>()));
      }
      expect(mock.requests, isEmpty);
    });

    test('shippingRates is sent without the cart key', () async {
      // The route prices a simulated cart and refuses a cart key (403).
      answerAll(3);
      final options = CoCartOptions(cartKey: 't_guest_key');
      final products = ProductsResource(httpFor(options), options);
      await products.shippingRates(154,
          quantity: 2, variation: {'attribute_pa_color': 'blue'});
      final req = mock.requests.last;
      expect(req.url.path, '/wp-json/cocart/v2/products/154/shipping-rates');
      expect(req.url.queryParameters,
          {'quantity': '2', 'variation[attribute_pa_color]': 'blue'});
      expect(req.headers['Cart-Key'], isNull);

      // Other requests keep the cart key.
      await products.find(154);
      expect(mock.requests.last.url.queryParameters['cart_key'], 't_guest_key');
      expect(mock.requests.last.headers['Cart-Key'], 't_guest_key');

      final custom = CoCartOptions(namespace: 'mystore');
      await ProductsResource(httpFor(custom), custom)
          .shippingRates('HOODIE/BLUE');
      expect(mock.requests.last.url.path,
          '/wp-json/mystore/v2/products/HOODIE%2FBLUE/shipping-rates');
    });
  });

  group('sessions', () {
    test('routes', () async {
      answerAll(4);
      final sessions = SessionsResource(
          httpFor(CoCartOptions(consumerKey: 'ck_x', consumerSecret: 'cs_x')));
      await sessions.all();
      await sessions.get('t_abc');
      await sessions.getItems('t_abc');
      await sessions.delete('t_abc');
      expect(calls(), [
        'GET /wp-json/cocart/v2/sessions',
        'GET /wp-json/cocart/v2/session/t_abc',
        'GET /wp-json/cocart/v2/session/t_abc/items',
        'DELETE /wp-json/cocart/v2/session/t_abc',
      ]);
    });
  });

  group('account', () {
    test('routes', () async {
      answerAll(15);
      final account = AccountResource(
          httpFor(CoCartOptions(username: 'user', password: 'pass')));
      await account.updateAddress({
        'billing_address': {'city': 'Paris'}
      });
      await account.cancelOrder(42);
      await account.verifyEmail('k3y', 7);
      await account.sendOrderEmailVerification();
      await account.verifyOrderEmail('k3y', 7);
      await account.getSubscriptions({'page': '2'});
      await account.getSubscription(9);
      await account.getSubscription(9, email: 'guest@example.com');
      await account.suspendSubscription(9);
      await account.reactivateSubscription(9);
      await account.cancelSubscription(9);
      await account.setSubscriptionAutoRenew(9, false);
      await account
          .updateSubscriptionPaymentMethod(9, {'payment_method': 'stripe'});
      await account.resubscribe(9);
      await account.cancelResubscribe(9);

      const base = '/wp-json/cocart/v2/my-account';
      expect(calls(), [
        'POST $base/address',
        'POST $base/orders/42/cancel',
        'GET $base/verify-email?key=k3y&user_id=7',
        'POST $base/verify-order-email',
        'GET $base/verify-order-email?key=k3y&user_id=7',
        'GET $base/subscriptions?page=2',
        'GET $base/subscriptions/9',
        'GET $base/subscriptions/9?email=guest%40example.com',
        'POST $base/subscriptions/9/suspend',
        'POST $base/subscriptions/9/reactivate',
        'POST $base/subscriptions/9/cancel',
        'POST $base/subscriptions/9/auto-renew',
        'POST $base/subscriptions/9/payment-method',
        'POST $base/subscriptions/9/resubscribe',
        'DELETE $base/subscriptions/9/resubscribe',
      ]);
      expect(bodyOf(mock.requests[11]), {'enabled': false});
    });

    test('register sends requested_username and requested_password', () async {
      // Not username/password: CoCart would treat those as a Basic Auth attempt.
      answerAll(2);
      final account = AccountResource(httpFor(CoCartOptions()));
      await account.register('jane@example.com',
          username: 'jane', password: 'a-strong-password');
      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/register');
      expect(bodyOf(mock.requests.last), {
        'email': 'jane@example.com',
        'requested_username': 'jane',
        'requested_password': 'a-strong-password',
      });
      expect(mock.requests.last.headers['Authorization'], isNull);

      await account.requestOrderWithdrawal({'order_number': '1042'});
      expect(
          call(mock.requests.last), 'POST /wp-json/cocart/v2/order-withdrawal');
    });
  });

  group('JWT', () {
    test('login posts to login and keeps the tokens from extras', () async {
      mock.enqueueJson({
        'extras': {'jwt_token': 'eyJ.a.b', 'jwt_refresh': 'refresh123'},
      });
      mock.enqueueJson({});
      final options = CoCartOptions();
      final auth = AuthManager(options, MemoryStorage());
      final http = CoCartHttpClient('https://example.com', options, auth, mock);
      await JwtResource(http, auth, options).login('jane', 'secret');

      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/login');
      expect(bodyOf(mock.requests.last),
          {'username': 'jane', 'password': 'secret'});
      expect(auth.isAuthenticated, isTrue);
      expect(auth.refreshToken, 'refresh123');

      await CartResource(http, options).get();
      expect(mock.requests.last.headers['Authorization'], 'Bearer eyJ.a.b');
    });

    test('verifyTwoFactor, refresh, validate and logout routes', () async {
      mock.enqueueJson({
        'extras': {'jwt_token': 'eyJ.a.b', 'jwt_refresh': 'refresh123'}
      });
      mock.enqueueJson(
          {'token': 'eyJ.new.token', 'refresh_token': 'refresh456'});
      mock.enqueueJson({});
      mock.enqueueJson({});
      final options = CoCartOptions();
      final auth = AuthManager(options, MemoryStorage());
      final jwt = JwtResource(
          CoCartHttpClient('https://example.com', options, auth, mock),
          auth,
          options);

      await jwt.verifyTwoFactor('jane', 'secret', '123456', provider: 'totp');
      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/login');
      expect(bodyOf(mock.requests.last)['2fa_code'], '123456');

      await jwt.refresh();
      expect(
          call(mock.requests.last), 'POST /wp-json/cocart/jwt/refresh-token');
      expect(bodyOf(mock.requests.last), {'refresh_token': 'refresh123'});
      expect(auth.refreshToken, 'refresh456');

      expect(await jwt.validate(), isTrue);
      expect(
          call(mock.requests.last), 'POST /wp-json/cocart/jwt/validate-token');
      expect(
          mock.requests.last.headers['Authorization'], 'Bearer eyJ.new.token');

      await jwt.logout();
      expect(call(mock.requests.last), 'POST /wp-json/cocart/v2/logout');
    });
  });

  test('batch sends the guest cart key', () async {
    // Without it, a guest's batch would run against a new, empty cart.
    answerAll(1);
    final http = httpFor(CoCartOptions(cartKey: 't_guest_key'));
    await http.batch([
      {'method': 'DELETE', 'path': '/cocart/v2/cart/item/abc'},
    ]);
    expect(call(mock.requests.last),
        'POST /wp-json/cocart/batch?cart_key=t_guest_key');
    expect(mock.requests.last.headers['Cart-Key'], 't_guest_key');
  });
}
