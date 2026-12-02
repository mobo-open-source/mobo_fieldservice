/// A product line on a task's sale order (`sale.order.line`): product, quantity
/// and unit price.
class TaskProductLine {
  /// Odoo order-line record id.
  final int id;
  /// Odoo `product.product` id; 0 when the line has no product.
  final int productId;
  /// Display name of the product.
  final String productName;
  /// Ordered quantity (`product_uom_qty`).
  final double qty;
  /// Unit price.
  final double priceUnit;
  /// Display name of the unit of measure.
  final String uomName;

  /// Creates a product line from already-parsed values.
  const TaskProductLine({
    required this.id,
    required this.productId,
    required this.productName,
    required this.qty,
    required this.priceUnit,
    required this.uomName,
  });

  /// Line total computed locally as quantity times unit price (no tax or discount).
  double get subtotal => qty * priceUnit;

  /// Builds a line from a `sale.order.line` read() map. A missing quantity
  /// defaults to 1 and a missing price to 0.
  factory TaskProductLine.fromMap(Map<String, dynamic> m) {
    String rel(dynamic v) {
      if (v is List && v.length >= 2) return v[1].toString();
      return '';
    }

    int relId(dynamic v) {
      if (v is List && v.isNotEmpty) return (v[0] as num).toInt();
      return 0;
    }

    return TaskProductLine(
      id: (m['id'] as num).toInt(),
      productId: relId(m['product_id']),
      productName: rel(m['product_id']),
      qty: (m['product_uom_qty'] as num?)?.toDouble() ?? 1.0,
      priceUnit: (m['price_unit'] as num?)?.toDouble() ?? 0.0,
      uomName: rel(m['product_uom_id']),
    );
  }
}

/// A product offered in the product picker, with its list price and unit of
/// measure.
class ProductSuggestion {
  /// Odoo `product.product` id.
  final int id;
  /// Display name, including the variant when there is one.
  final String name;
  /// Default sales price.
  final double listPrice;
  /// Display name of the unit of measure.
  final String uomName;

  /// Creates a suggestion from already-parsed values.
  const ProductSuggestion({
    required this.id,
    required this.name,
    required this.listPrice,
    required this.uomName,
  });

  /// Returns the first of [a] / [b] that is a non-blank string (trimmed), or an
  /// empty string when neither is.
  static String _firstText(dynamic a, dynamic b) {
    for (final v in [a, b]) {
      final text = v is String ? v.trim() : '';
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  /// Builds a suggestion from a `product.product` read() map.
  factory ProductSuggestion.fromMap(Map<String, dynamic> m) {
    String rel(dynamic v) {
      if (v is List && v.length >= 2) return v[1].toString();
      return '';
    }

    return ProductSuggestion(
      id: (m['id'] as num).toInt(),
      // `name` is only the template's name, the same for every variant;
      // `display_name` adds the variant, e.g. "Screens (White, XS)".
      name: _firstText(m['display_name'], m['name']),
      listPrice: (m['list_price'] as num?)?.toDouble() ?? 0.0,
      uomName: rel(m['uom_id']),
    );
  }
}
