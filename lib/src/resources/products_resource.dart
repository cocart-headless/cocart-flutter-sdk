import '../cocart_options.dart';
import '../errors/version_error.dart';
import '../http/http_client.dart';
import '../http/response.dart';

/// The sort orders CoCart accepts for products. Sort by price with
/// [priceAsc] or [priceDesc]: CoCart rejects `price`. [relevance] and [rand]
/// need CoCart Starter.
enum ProductOrderBy {
  date('date'),
  id('id'),
  menuOrder('menu_order'),
  include('include'),
  title('title'),
  slug('slug'),
  name('name'),
  alphabetical('alphabetical'),
  reverseAlpha('reverse_alpha'),
  popularity('popularity'),
  sales('sales'),
  rating('rating'),
  reviewCount('review_count'),
  byStock('by_stock'),
  onSaleFirst('on_sale_first'),
  featuredFirst('featured_first'),
  priceAsc('price_asc'),
  priceDesc('price_desc'),
  relevance('relevance'),
  rand('rand');

  const ProductOrderBy(this.value);

  /// The value CoCart takes for `orderby`.
  final String value;
}

/// Sort direction.
enum SortOrder {
  asc('asc'),
  desc('desc');

  const SortOrder(this.value);
  final String value;
}

/// A product's stock status.
enum StockStatus {
  inStock('instock'),
  outOfStock('outofstock'),
  onBackorder('onbackorder');

  const StockStatus(this.value);
  final String value;
}

/// Products resource — accessed via `client.products()`.
///
/// Mirrors the TS SDK's products resource. Methods marked "CoCart Starter only"
/// throw [VersionError] when `mainPlugin` is `'legacy'`.
class ProductsResource {
  final CoCartHttpClient _http;
  final CoCartOptions _options;

  ProductsResource(this._http, this._options);

  void _requireStarter(String method) {
    if (_options.mainPlugin == 'legacy') {
      throw VersionError(
          '$method requires CoCart Starter — not available in legacy mode');
    }
  }

  // --- Listing ---

  /// List products. The list is under `products`, with `page`, `total_pages`
  /// and `total_products` alongside. Common [filters]: `per_page`, `page`,
  /// `search`, `category`, `tag`, `brand`, `featured`, `on_sale`,
  /// `min_price`, `max_price`, `stock_status`, `orderby`, `order` and
  /// `_fields`.
  Future<CoCartResponse> all([Map<String, String>? filters]) =>
      _http.get('products', queryParams: filters);

  /// Search products by keyword.
  Future<CoCartResponse> search(String term, [Map<String, String>? filters]) =>
      all({...?filters, 'search': term});

  /// Products in the category with this slug.
  Future<CoCartResponse> byCategory(String slug,
          [Map<String, String>? filters]) =>
      all({...?filters, 'category': slug});

  /// Products with the tag with this slug.
  Future<CoCartResponse> byTag(String slug, [Map<String, String>? filters]) =>
      all({...?filters, 'tag': slug});

  /// Featured products.
  Future<CoCartResponse> featured([Map<String, String>? filters]) =>
      all({...?filters, 'featured': 'true'});

  /// Products on sale.
  Future<CoCartResponse> onSale([Map<String, String>? filters]) =>
      all({...?filters, 'on_sale': 'true'});

  /// Products priced between [minPrice] and [maxPrice] (either may be left out).
  Future<CoCartResponse> byPriceRange(
          {String? minPrice, String? maxPrice, Map<String, String>? filters}) =>
      all({
        ...?filters,
        if (minPrice != null) 'min_price': minPrice,
        if (maxPrice != null) 'max_price': maxPrice,
      });

  /// Products sorted by [field]. Sort by price with [ProductOrderBy.priceAsc]
  /// or [ProductOrderBy.priceDesc].
  Future<CoCartResponse> sortBy(ProductOrderBy field,
          [SortOrder order = SortOrder.asc, Map<String, String>? filters]) =>
      all({...?filters, 'orderby': field.value, 'order': order.value});

  /// Products with this stock status.
  Future<CoCartResponse> byStockStatus(StockStatus status,
          [Map<String, String>? filters]) =>
      all({...?filters, 'stock_status': status.value});

  /// A page of products.
  Future<CoCartResponse> paginate(int page,
          [int perPage = 10, Map<String, String>? filters]) =>
      all({...?filters, 'page': '$page', 'per_page': '$perPage'});

  // --- Single product ---

  /// Get a single product by ID or SKU. `GET products/{id}` accepts either
  /// the numeric product/variation ID or the product's SKU in the same path
  /// segment (documented in both the CoCart Starter and CoCart Community v2
  /// OpenAPI specs as "Unique identifier for the product (ID or SKU)").
  Future<CoCartResponse> find(Object id, [Map<String, String>? params]) =>
      _http.get('products/$id', queryParams: params);

  /// Get a single product by slug (`GET products/{slug}`). CoCart Starter only.
  Future<CoCartResponse> findBySlug(String slug,
      [Map<String, String>? params]) {
    _requireStarter('findBySlug');
    return _http.get('products/${Uri.encodeComponent(slug)}',
        queryParams: params);
  }

  // --- Variations ---

  /// A variable product's variations.
  Future<CoCartResponse> variations(int productId,
          [Map<String, String>? params]) =>
      _http.get('products/$productId/variations', queryParams: params);

  /// A single variation. CoCart Starter only.
  Future<CoCartResponse> variation(int productId, int variationId,
      [Map<String, String>? params]) {
    _requireStarter('variation');
    return _http.get('products/$productId/variations/$variationId',
        queryParams: params);
  }

  // --- Categories and tags ---

  /// Product categories.
  Future<CoCartResponse> categories([Map<String, String>? params]) =>
      _http.get('products/categories', queryParams: params);

  /// A single category by ID. CoCart Starter only.
  Future<CoCartResponse> category(int id, [Map<String, String>? params]) {
    _requireStarter('category');
    return _http.get('products/categories/$id', queryParams: params);
  }

  /// Product tags.
  Future<CoCartResponse> tags([Map<String, String>? params]) =>
      _http.get('products/tags', queryParams: params);

  /// A single tag by ID. CoCart Starter only.
  Future<CoCartResponse> tag(int id, [Map<String, String>? params]) {
    _requireStarter('tag');
    return _http.get('products/tags/$id', queryParams: params);
  }

  // --- Attributes ---

  /// Product attributes.
  Future<CoCartResponse> attributes([Map<String, String>? params]) =>
      _http.get('products/attributes', queryParams: params);

  /// A single attribute by ID.
  Future<CoCartResponse> attribute(int id, [Map<String, String>? params]) =>
      _http.get('products/attributes/$id', queryParams: params);

  /// An attribute's terms, e.g. every color.
  Future<CoCartResponse> attributeTerms(int attributeId,
          [Map<String, String>? params]) =>
      _http.get('products/attributes/$attributeId/terms', queryParams: params);

  /// A single term of an attribute.
  Future<CoCartResponse> attributeTerm(int attributeId, int termId,
          [Map<String, String>? params]) =>
      _http.get('products/attributes/$attributeId/terms/$termId',
          queryParams: params);

  /// A single attribute by slug, e.g. `color`. CoCart Starter only.
  Future<CoCartResponse> attributeBySlug(String slug,
      [Map<String, String>? params]) {
    _requireStarter('attributeBySlug');
    return _http.get('products/attributes/${Uri.encodeComponent(slug)}',
        queryParams: params);
  }

  /// An attribute's terms, by the attribute's slug. CoCart Starter only.
  Future<CoCartResponse> attributeTermsBySlug(String slug,
      [Map<String, String>? params]) {
    _requireStarter('attributeTermsBySlug');
    return _http.get('products/attributes/${Uri.encodeComponent(slug)}/terms',
        queryParams: params);
  }

  /// A single term by slug, of an attribute by slug. CoCart Starter only.
  Future<CoCartResponse> attributeTermBySlug(
      String attributeSlug, String termSlug,
      [Map<String, String>? params]) {
    _requireStarter('attributeTermBySlug');
    return _http.get(
        'products/attributes/${Uri.encodeComponent(attributeSlug)}/terms/${Uri.encodeComponent(termSlug)}',
        queryParams: params);
  }

  // --- Brands ---

  /// Product brands. CoCart Starter only.
  Future<CoCartResponse> brands([Map<String, String>? params]) {
    _requireStarter('brands');
    return _http.get('products/brands', queryParams: params);
  }

  /// A single brand by ID. CoCart Starter only.
  Future<CoCartResponse> brand(int id, [Map<String, String>? params]) {
    _requireStarter('brand');
    return _http.get('products/brands/$id', queryParams: params);
  }

  /// Products of the brand with this slug. CoCart Starter only.
  Future<CoCartResponse> byBrand(String slug, [Map<String, String>? filters]) {
    _requireStarter('byBrand');
    return all({...?filters, 'brand': slug});
  }

  // --- Reviews ---

  /// Product reviews.
  Future<CoCartResponse> reviews([Map<String, String>? params]) =>
      _http.get('products/reviews', queryParams: params);

  /// The reviews of one product.
  Future<CoCartResponse> productReviews(int productId,
          [Map<String, String>? params]) =>
      reviews({...?params, 'product': '$productId'});

  /// The authenticated customer's product reviews
  /// (`GET products/reviews/mine`). CoCart Starter only.
  Future<CoCartResponse> myReviews([Map<String, String>? params]) {
    _requireStarter('myReviews');
    return _http.get('products/reviews/mine', queryParams: params);
  }

  /// Post a product review: `product_id`, `review`, `rating` (1–5), and for
  /// a guest `reviewer` and `reviewer_email`.
  Future<CoCartResponse> createReview(Map<String, dynamic> review) =>
      _http.post('products/reviews', body: review);

  // --- Shipping rates (CoCart Plus) ---

  /// Shipping rates for a product before it's added to the cart (CoCart
  /// Plus). [productId] may be a variation ID or a SKU.
  ///
  /// Sent without the cart key: the route prices a simulated cart and
  /// refuses one (`400 cocart_calculate_product_shipping_rates_cart_access_denied`).
  /// External and grouped products can't be priced (400).
  Future<CoCartResponse> shippingRates(Object productId,
      {int? quantity,
      Map<String, String>? variation,
      Map<String, String>? itemData}) {
    final query = <String, String>{
      if (quantity != null) 'quantity': '$quantity',
      for (final e in (variation ?? const {}).entries)
        'variation[${e.key}]': e.value,
      for (final e in (itemData ?? const {}).entries)
        'item_data[${e.key}]': e.value,
    };
    final id = Uri.encodeComponent(productId.toString());
    return _http.getRaw('${_options.namespace}/v2/products/$id/shipping-rates',
        queryParams: query, includeCartKey: false);
  }

  // --- SEO (CoCart SEO Pack) ---

  /// SEO metadata, Open Graph, Twitter card and Schema.org data for a
  /// product (CoCart SEO Pack).
  Future<CoCartResponse> seo(int productId) =>
      _http.get('products/$productId/seo');

  /// SEO data for a product by slug (CoCart SEO Pack).
  Future<CoCartResponse> seoBySlug(String slug) =>
      _http.get('products/${Uri.encodeComponent(slug)}/seo');
}
