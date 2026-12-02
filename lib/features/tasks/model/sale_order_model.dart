/// A sale order linked to a task / visit, as shown in the list.
class SaleOrderSummary {
  /// Odoo `sale.order` record id.
  final int id;
  /// Order reference, e.g. `S00012`.
  final String name;
  /// Raw Odoo order state (`draft`, `sent`, `sale`, `cancel`).
  final String state;
  /// Display name of the customer (partner); empty when unset.
  final String customer;
  /// Display name of the salesperson; empty when unset.
  final String salesperson;
  /// Order date as returned by Odoo (a UTC datetime string).
  final String dateOrder;
  /// Quotation expiration date as returned by Odoo; empty when unset.
  final String validityDate;
  /// Customer reference (`client_order_ref`).
  final String customerRef;
  /// Raw Odoo invoice status (`no`, `to invoice`, `invoiced`, `upselling`).
  final String invoiceStatus;
  /// Total before tax.
  final double amountUntaxed;
  /// Total tax amount.
  final double amountTax;
  /// Total including tax.
  final double amountTotal;
  /// Currency symbol prepended by [money].
  final String currencySymbol;
  /// Ids of the order lines (`order_line`), fetched separately for the detail view.
  final List<int> lineIds;

  /// Creates a summary from already-parsed values; see [SaleOrderSummary.fromMap].
  const SaleOrderSummary({
    required this.id,
    required this.name,
    required this.state,
    required this.customer,
    required this.salesperson,
    required this.dateOrder,
    required this.validityDate,
    required this.customerRef,
    required this.invoiceStatus,
    required this.amountUntaxed,
    required this.amountTax,
    required this.amountTotal,
    required this.currencySymbol,
    required this.lineIds,
  });

  /// Builds a summary from a `sale.order` read() map.
  ///
  /// Missing or `false` values become empty strings / zero, and many2one pairs
  /// (`[id, name]`) are reduced to their display name. The currency symbol is
  /// not part of the record, so the caller supplies it as [currencySymbol].
  factory SaleOrderSummary.fromMap(
    Map<String, dynamic> m, {
    String currencySymbol = '',
  }) {
    String rel(dynamic v) =>
        (v is List && v.length >= 2) ? v[1].toString() : '';
    String str(dynamic v) => v is String ? v : '';
    double num0(dynamic v) => (v is num) ? v.toDouble() : 0.0;

    return SaleOrderSummary(
      id: (m['id'] as num).toInt(),
      name: str(m['name']),
      state: str(m['state']),
      customer: rel(m['partner_id']),
      salesperson: rel(m['user_id']),
      dateOrder: str(m['date_order']),
      validityDate: str(m['validity_date']),
      customerRef: str(m['client_order_ref']),
      invoiceStatus: str(m['invoice_status']),
      amountUntaxed: num0(m['amount_untaxed']),
      amountTax: num0(m['amount_tax']),
      amountTotal: num0(m['amount_total']),
      currencySymbol: currencySymbol,
      lineIds: [
        if (m['order_line'] is List)
          for (final i in m['order_line'] as List)
            if (i is num) i.toInt(),
      ],
    );
  }

  /// Human-readable order state, mirroring the labels Odoo shows.
  String get stateLabel => switch (state) {
    'draft' => 'Quotation',
    'sent' => 'Quotation Sent',
    'sale' => 'Sales Order',
    'cancel' => 'Cancelled',
    _ => state.isEmpty ? '-' : state,
  };

  /// Human-readable invoice status; empty for an unknown status.
  String get invoiceStatusLabel => switch (invoiceStatus) {
    'no' => 'Nothing to Invoice',
    'to invoice' => 'To Invoice',
    'invoiced' => 'Fully Invoiced',
    'upselling' => 'Upselling Opportunity',
    _ => '',
  };

  /// Formats [v] with [currencySymbol] and two decimals.
  String money(double v) => '$currencySymbol${v.toStringAsFixed(2)}';
}

/// One line of a sale order (product, section header or note).
class SaleOrderLine {
  /// Odoo `sale.order.line` record id.
  final int id;
  /// Line description (`name`); for section / note lines this is the text.
  final String name;
  /// Display name of the product; empty for section / note lines.
  final String productName;
  /// Odoo `display_type`: empty for a product line, `line_section` or `line_note`.
  final String displayType; // '' (product), 'line_section', 'line_note'
  /// Ordered quantity (`product_uom_qty`).
  final double qty;
  /// Quantity delivered so far.
  final double qtyDelivered;
  /// Quantity invoiced so far.
  final double qtyInvoiced;
  /// Unit price before discount.
  final double priceUnit;
  /// Discount percentage.
  final double discount;
  /// Line subtotal excluding tax (`price_subtotal`).
  final double subtotal;

  /// Creates a line from already-parsed values; see [SaleOrderLine.fromMap].
  const SaleOrderLine({
    required this.id,
    required this.name,
    required this.productName,
    required this.displayType,
    required this.qty,
    required this.qtyDelivered,
    required this.qtyInvoiced,
    required this.priceUnit,
    required this.discount,
    required this.subtotal,
  });

  /// Whether this line is a section header rather than a product.
  bool get isSection => displayType == 'line_section';
  /// Whether this line is a free-text note rather than a product.
  bool get isNote => displayType == 'line_note';

  /// Builds a line from a `sale.order.line` read() map, defaulting missing
  /// values to empty strings / zero.
  factory SaleOrderLine.fromMap(Map<String, dynamic> m) {
    double num0(dynamic v) => (v is num) ? v.toDouble() : 0.0;
    final product = m['product_id'];
    return SaleOrderLine(
      id: (m['id'] as num).toInt(),
      name: m['name'] is String ? m['name'] as String : '',
      productName: (product is List && product.length >= 2)
          ? product[1].toString()
          : '',
      displayType: m['display_type'] is String ? m['display_type'] as String : '',
      qty: num0(m['product_uom_qty']),
      qtyDelivered: num0(m['qty_delivered']),
      qtyInvoiced: num0(m['qty_invoiced']),
      priceUnit: num0(m['price_unit']),
      discount: num0(m['discount']),
      subtotal: num0(m['price_subtotal']),
    );
  }
}
