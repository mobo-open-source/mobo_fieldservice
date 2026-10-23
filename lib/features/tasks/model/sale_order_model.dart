/// A sale order linked to a task / visit, as shown in the list.
class SaleOrderSummary {
  final int id;
  final String name;
  final String state;
  final String customer;
  final String salesperson;
  final String dateOrder;
  final String validityDate;
  final String customerRef;
  final String invoiceStatus;
  final double amountUntaxed;
  final double amountTax;
  final double amountTotal;
  final String currencySymbol;
  final List<int> lineIds;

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

  String get stateLabel => switch (state) {
    'draft' => 'Quotation',
    'sent' => 'Quotation Sent',
    'sale' => 'Sales Order',
    'cancel' => 'Cancelled',
    _ => state.isEmpty ? '-' : state,
  };

  String get invoiceStatusLabel => switch (invoiceStatus) {
    'no' => 'Nothing to Invoice',
    'to invoice' => 'To Invoice',
    'invoiced' => 'Fully Invoiced',
    'upselling' => 'Upselling Opportunity',
    _ => '',
  };

  String money(double v) => '$currencySymbol${v.toStringAsFixed(2)}';
}

/// One line of a sale order (product, section header or note).
class SaleOrderLine {
  final int id;
  final String name;
  final String productName;
  final String displayType; // '' (product), 'line_section', 'line_note'
  final double qty;
  final double qtyDelivered;
  final double qtyInvoiced;
  final double priceUnit;
  final double discount;
  final double subtotal;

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

  bool get isSection => displayType == 'line_section';
  bool get isNote => displayType == 'line_note';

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
