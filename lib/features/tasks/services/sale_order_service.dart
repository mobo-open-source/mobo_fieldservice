
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/sale_order_model.dart';

/// Reads the sale orders linked to a task (Odoo 17-19, `project.task`) or a
/// visit (Odoo 20, `planning.slot`), and one order's lines.
class SaleOrderService {
  /// Fields read from `sale.order` for an order summary.
  static const _orderFields = [
    'name',
    'state',
    'partner_id',
    'user_id',
    'date_order',
    'validity_date',
    'client_order_ref',
    'invoice_status',
    'amount_untaxed',
    'amount_tax',
    'amount_total',
    'currency_id',
    'order_line',
  ];

  /// Fields read from `sale.order.line` for an order line.
  static const _lineFields = [
    'name',
    'product_id',
    'display_type',
    'product_uom_qty',
    'qty_delivered',
    'qty_invoiced',
    'price_unit',
    'discount',
    'price_subtotal',
  ];

  /// Cache of currency id to symbol, shared across instances to avoid repeated reads.
  static final Map<int, String> _symbols = {};

  /// Calls [method] on [model] through the Odoo session (company-aware) and returns the raw result.
  Future<dynamic> _call(
    String model,
    String method,
    List<dynamic> args, [
    Map<String, dynamic> kwargs = const {},
  ]) => OdooSessionManager.callKwWithCompany({
    'model': model,
    'method': method,
    'args': args,
    'kwargs': kwargs,
  });

  /// Every lookup is best-effort on its own: a server without the optional
  /// field just contributes nothing instead of failing the whole list.
  Future<Set<int>> _linkedOrderIds(int taskId) async {
    final ids = <int>{};
    final planning = await FsmGateway.isPlanning();
    final model = planning ? 'planning.slot' : 'project.task';

    try {
      final rows = await _call(model, 'read', [
        [taskId],
        ['sale_order_id'],
      ]);
      if (rows is List && rows.isNotEmpty) {
        final v = rows.first['sale_order_id'];
        if (v is List && v.isNotEmpty && v.first is num) {
          ids.add((v.first as num).toInt());
        }
      }
    } catch (_) {
      // The model or field may not exist on this Odoo version; skip it.
    }

    // Quotations created from the task / visit itself.
    final sourceField = planning ? 'planning_slot_id' : 'task_id';
    try {
      final rows = await _call('sale.order', 'search_read', [
        [
          [sourceField, '=', taskId],
        ],
      ], {'fields': ['id']});
      if (rows is List) {
        for (final r in rows) {
          if (r is Map && r['id'] is num) ids.add((r['id'] as num).toInt());
        }
      }
    } catch (_) {
      // The model or field may not exist on this Odoo version; skip it.
    }
    return ids;
  }

  /// Resolves the symbol of an Odoo many2one [currency] value (`[id, name]`).
  ///
  /// Returns an empty string when the value is malformed or the lookup fails.
  Future<String> _currencySymbol(dynamic currency) async {
    if (currency is! List || currency.isEmpty || currency.first is! num) {
      return '';
    }
    final id = (currency.first as num).toInt();
    final cached = _symbols[id];
    if (cached != null) return cached;
    try {
      final rows = await _call('res.currency', 'read', [
        [id],
        ['symbol'],
      ]);
      final symbol = (rows is List && rows.isNotEmpty)
          ? rows.first['symbol']?.toString() ?? ''
          : '';
      return _symbols[id] = symbol;
    } catch (_) {
      return '';
    }
  }

  /// The sale orders linked to [taskId], newest first. Throws if the orders
  /// themselves can't be read, so the screen can offer a retry.
  Future<List<SaleOrderSummary>> fetchLinkedOrders(int taskId) async {
    final ids = await _linkedOrderIds(taskId);
    if (ids.isEmpty) return [];
    final rows = await _call('sale.order', 'read', [
      ids.toList(),
      _orderFields,
    ]);
    if (rows is! List) return [];
    final orders = <SaleOrderSummary>[];
    for (final r in rows.whereType<Map<String, dynamic>>()) {
      orders.add(
        SaleOrderSummary.fromMap(
          r,
          currencySymbol: await _currencySymbol(r['currency_id']),
        ),
      );
    }
    orders.sort((a, b) => b.id.compareTo(a.id));
    return orders;
  }

  /// Number of linked orders; 0 when none or when it can't be determined.
  Future<int> countLinkedOrders(int taskId) async {
    try {
      return (await _linkedOrderIds(taskId)).length;
    } catch (_) {
      return 0;
    }
  }

  /// Loads the lines of [order], keeping the order's own line sequence
  /// (section and note lines stay with their products).
  Future<List<SaleOrderLine>> fetchLines(SaleOrderSummary order) async {
    if (order.lineIds.isEmpty) return [];
    final rows = await _call('sale.order.line', 'read', [
      order.lineIds,
      _lineFields,
    ]);
    if (rows is! List) return [];
    final byId = {
      for (final r in rows.whereType<Map<String, dynamic>>())
        (r['id'] as num).toInt(): SaleOrderLine.fromMap(r),
    };
    // Keep the order's own line order (sections stay with their lines).
    return [
      for (final id in order.lineIds)
        if (byId[id] != null) byId[id]!,
    ];
  }
}
