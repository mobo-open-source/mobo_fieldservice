import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/sale_order_model.dart';
import 'package:mobo_feild_service/features/tasks/pages/task_sale_orders_screen.dart';

void main() {
  test('order summary parses an Odoo row', () {
    final o = SaleOrderSummary.fromMap({
      'id': 7,
      'name': 'S00039',
      'state': 'sale',
      'partner_id': [3, 'Acme Corporation'],
      'user_id': false,
      'date_order': '2026-10-16 10:30:00',
      'validity_date': false,
      'amount_untaxed': 100.0,
      'amount_tax': 15,
      'amount_total': 115.0,
      'invoice_status': 'to invoice',
      'order_line': [1, 2],
    }, currencySymbol: '\$');
    expect(o.customer, 'Acme Corporation');
    expect(o.salesperson, '');
    expect(o.stateLabel, 'Sales Order');
    expect(o.invoiceStatusLabel, 'To Invoice');
    expect(o.lineIds, [1, 2]);
    expect(o.money(o.amountTotal), '\$115.00');
  });

  test('line kinds are recognised', () {
    final section = SaleOrderLine.fromMap({
      'id': 1, 'name': 'Materials', 'display_type': 'line_section',
    });
    final product = SaleOrderLine.fromMap({
      'id': 2, 'name': 'Door', 'product_id': [9, 'Pine Door'],
      'display_type': false, 'product_uom_qty': 2, 'price_unit': 10.5,
      'price_subtotal': 21,
    });
    expect(section.isSection, isTrue);
    expect(product.isSection, isFalse);
    expect(product.productName, 'Pine Door');
    expect(product.subtotal, 21.0);
  });

  test('order dates are formatted, bad input is kept', () {
    expect(formatOrderDate(''), '');
    expect(formatOrderDate('2026-10-20'), 'Oct 20, 2026');
    expect(formatOrderDate('not a date'), 'not a date');
  });
}
