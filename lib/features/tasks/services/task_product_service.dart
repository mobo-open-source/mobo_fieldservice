
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/task_product_model.dart';

/// The company's travel-fee setup (Odoo 20 Field Service): which product is
/// billed and whether it's a fixed fee or per distance.
class TravelFeeConfig {
  /// Id of the `product.product` billed as the travel fee.
  final int productId;
  /// Display name of the travel fee product.
  final String name;
  /// List price of the travel fee product (per visit or per distance unit).
  final double unitPrice;
  /// True when the fee is charged per distance travelled, false for a fixed fee.
  final bool perDistance;
  /// Creates a travel fee configuration.
  const TravelFeeConfig({
    required this.productId,
    required this.name,
    required this.unitPrice,
    required this.perDistance,
  });
}

/// A travel fee line the technician added by hand, held aside while the visit
/// is completed (see [TaskProductService.releaseManualTravelFee]).
class ManualTravelFee {
  /// Quantity of the removed fee line(s), summed.
  final double qty;
  /// Unit price of the removed fee line.
  final double price;
  /// Creates a record of a manually added travel fee.
  const ManualTravelFee(this.qty, this.price);
}

/// Reads and writes the material (product) lines of a task (Odoo 17-19) or a visit
/// (Odoo 20 Planning), as `sale.order.line` records on the linked sale order, plus
/// product search and the Odoo 20 travel fee handling.
///
/// Every call returns plain values; failures are reported as null/false/empty
/// unless a method says otherwise.
class TaskProductService {
  /// Fetches the FSM material lines for this task.
  /// Resolves the sale_order_id from the task first, then reads lines
  /// from that order — matching what action_fsm_view_material uses.
  Future<List<TaskProductLine>> fetchLines(int taskId) async {
    if (await FsmGateway.isPlanning()) return _fetchLinesPlanning(taskId);
    try {
      // Pin an explicit company context for every call below so this read
      // always agrees with the context addLine() used to write — otherwise
      // a drifted ambient company context can hide a just-created order/line
      /// behind Odoo's multi-company record rules.
      final companyId = await OdooSessionManager.getSelectedCompanyId();
      final allowedCompanyIds = companyId != null ? [companyId] : null;

      // Step 1: get sale_order_id from the task
      final taskRes = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'project.task',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', taskId],
            ],
          ],
          'kwargs': {
            'fields': ['sale_order_id'],
            'limit': 1,
          },
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (taskRes is! List || taskRes.isEmpty) return [];
      final raw = taskRes.first['sale_order_id'];
      int? orderId;
      if (raw is List && raw.isNotEmpty) {
        orderId = (raw[0] as num).toInt();
      }
      if (orderId == null) return [];

      // Step 2: read lines from the sale order, scoped to this task —
      // a single sale order can be shared by several FSM tasks, so we must
      // filter by task_id (matching Odoo's own material-line computation)
      // rather than order_id alone.
      final result = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'sale.order.line',
          'method': 'search_read',
          'args': [
            [
              ['order_id', '=', orderId],
              ['task_id', '=', taskId],
              ['product_uom_qty', '>', 0],
              ['is_downpayment', '=', false],
              ['display_type', '=', false],
            ],
          ],
          'kwargs': {
            'fields': [
              'id',
              'product_id',
              'product_uom_qty',
              'price_unit',
              'product_uom_id',
            ],
            'order': 'id asc',
          },
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (result is! List) return [];
      return result
          .whereType<Map<String, dynamic>>()
          .map(TaskProductLine.fromMap)
          .toList();
    } catch (_) {
      rethrow;
    }
  }

  /// Odoo 20 Planning: materials are `sale.order.line` rows linked via
  /// `planning_slot_id` (not `task_id`), off the visit's own
  /// `sale_order_id` (not a task's).
  Future<List<TaskProductLine>> _fetchLinesPlanning(int slotId) async {
    try {
      final companyId = await OdooSessionManager.getSelectedCompanyId();
      final allowedCompanyIds = companyId != null ? [companyId] : null;

      final slotRes = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'planning.slot',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', slotId],
            ],
          ],
          'kwargs': {
            'fields': ['sale_order_id'],
            'limit': 1,
          },
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (slotRes is! List || slotRes.isEmpty) return [];
      final raw = slotRes.first['sale_order_id'];
      int? orderId;
      if (raw is List && raw.isNotEmpty) {
        orderId = (raw[0] as num).toInt();
      }
      if (orderId == null) return [];

      final result = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'sale.order.line',
          'method': 'search_read',
          'args': [
            [
              ['order_id', '=', orderId],
              ['planning_slot_id', '=', slotId],
              ['product_uom_qty', '>', 0],
              ['is_downpayment', '=', false],
              ['display_type', '=', false],
            ],
          ],
          'kwargs': {
            'fields': [
              'id',
              'product_id',
              'product_uom_qty',
              'price_unit',
              'product_uom_id',
            ],
            'order': 'id asc',
          },
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (result is! List) return [];
      return result
          .whereType<Map<String, dynamic>>()
          .map(TaskProductLine.fromMap)
          .toList();
    } catch (_) {
      rethrow;
    }
  }

  /// Per-company cache of currency symbols, filled by the lookup below.
  static final Map<int, String> _currencySymbols = {};

  /// Symbol of the current company's currency (e.g. "$"), or '' if it
  /// can't be read. Cached per company.
  Future<String> fetchCurrencySymbol() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final companyId = session?.companyId;
      if (companyId == null) return '';
      final cached = _currencySymbols[companyId];
      if (cached != null) return cached;
      final company = await OdooSessionManager.callKwWithCompany({
        'model': 'res.company',
        'method': 'read',
        'args': [
          [companyId],
          ['currency_id'],
        ],
        'kwargs': {},
      });
      final cur = (company is List && company.isNotEmpty)
          ? company.first['currency_id']
          : null;
      if (cur is! List || cur.isEmpty) return '';
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'res.currency',
        'method': 'read',
        'args': [
          [cur.first],
          ['symbol'],
        ],
        'kwargs': {},
      });
      final symbol = (rows is List && rows.isNotEmpty)
          ? rows.first['symbol']?.toString() ?? ''
          : '';
      return _currencySymbols[companyId] = symbol;
    } catch (_) {
      return '';
    }
  }

  /// Odoo 20 only: the company's travel-fee product, or null when travel
  /// fees are switched off / not available on this server.
  Future<TravelFeeConfig?> fetchTravelFeeConfig() async {
    if (!await FsmGateway.isPlanning()) return null;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final companyId = session?.companyId;
      if (companyId == null) return null;
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'res.company',
        'method': 'read',
        'args': [
          [companyId],
          [
            'field_service_travel_fees',
            'field_service_travel_fees_mode',
            'travel_time_invoicing_product_id',
          ],
        ],
        'kwargs': {},
      });
      if (rows is! List || rows.isEmpty) return null;
      final c = rows.first as Map<String, dynamic>;
      final tmpl = c['travel_time_invoicing_product_id'];
      if (c['field_service_travel_fees'] != true ||
          tmpl is! List ||
          tmpl.isEmpty) {
        return null;
      }
      final products = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [
          [
            ['product_tmpl_id', '=', tmpl.first],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name', 'list_price'],
          'limit': 1,
        },
      });
      if (products is! List || products.isEmpty) return null;
      final p = products.first as Map<String, dynamic>;
      return TravelFeeConfig(
        productId: (p['id'] as num).toInt(),
        name: p['name']?.toString() ?? 'Travel fee',
        unitPrice: (p['list_price'] as num?)?.toDouble() ?? 0.0,
        perDistance: c['field_service_travel_fees_mode'] == 'distance',
      );
    } catch (_) {
      return null;
    }
  }

  /// Set when completing a visit could not keep a hand-added travel fee; the
  /// screen shows it once, then clears it.
  static String? lastTravelFeeNote;

  /// Whether the visit [slotId] is under warranty (false when the server has no such field).
  Future<bool> _slotUnderWarranty(int slotId) async {
    final slotFields = await FsmGateway.slotFieldNames();
    if (!slotFields.contains('under_warranty')) return false;
    final rows = await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'read',
      'args': [
        [slotId],
        ['under_warranty'],
      ],
      'kwargs': {},
    });
    return rows is List &&
        rows.isNotEmpty &&
        (rows.first as Map)['under_warranty'] == true;
  }

  /// Odoo adds its own travel fee when a visit is completed and doesn't look
  /// for one added earlier, which would leave two fee lines. So a hand-added
  /// fee is taken off just before completion (returned here) and checked
  /// again right after by [restoreTravelFee]: if Odoo added its own, nothing
  /// more is done; if it couldn't, the technician's fee is put back.
  /// Returns null when there is nothing to hold aside (no fee, travel fees
  /// off, or under warranty -- Odoo adds none then).
  Future<ManualTravelFee?> releaseManualTravelFee(int slotId) async {
    lastTravelFeeNote = null;
    if (!await FsmGateway.isPlanning()) return null;
    try {
      final cfg = await fetchTravelFeeConfig();
      if (cfg == null || await _slotUnderWarranty(slotId)) return null;
      final mine = (await _fetchLinesPlanning(
        slotId,
      )).where((l) => l.productId == cfg.productId).toList();
      if (mine.isEmpty) return null;

      final fee = ManualTravelFee(
        mine.fold<double>(0, (sum, l) => sum + l.qty),
        mine.first.priceUnit,
      );
      for (final line in mine) {
        if (!await deleteLine(line.id)) {
          // Couldn't take it off: leave things as they are.
          return null;
        }
      }
      return fee;
    } catch (_) {
      return null;
    }
  }

  /// Second half of [releaseManualTravelFee].
  Future<void> restoreTravelFee(
    int slotId,
    ManualTravelFee? fee, {
    required bool completed,
  }) async {
    if (fee == null) return;
    try {
      final cfg = await fetchTravelFeeConfig();
      if (cfg == null) return;
      if (completed) {
        final lines = await _fetchLinesPlanning(slotId);
        if (lines.any((l) => l.productId == cfg.productId)) return;
      }
      final id = await _addLinePlanning(
        slotId: slotId,
        productId: cfg.productId,
        qty: fee.qty,
        priceUnit: fee.price,
      );
      if (id == null) {
        lastTravelFeeNote =
            'The travel fee you added could not be kept. Please add it again.';
      }
    } catch (_) {
      lastTravelFeeNote =
          'The travel fee you added could not be kept. Please add it again.';
    }
  }

  /// Adds the travel fee to the visit's sale order. Returns null on success,
  /// or a message.
  Future<String?> addTravelFee({
    required int slotId,
    required TravelFeeConfig config,
    required double qty,
  }) async {
    final id = await _addLinePlanning(
      slotId: slotId,
      productId: config.productId,
      qty: qty,
      priceUnit: config.unitPrice,
    );
    return id == null ? 'Failed to add the travel fee.' : null;
  }

  /// Makes `display_name` read "Screens (White, XS)" without the "[CODE]"
  /// prefix, like the product lines already shown on the task.
  static const Map<String, dynamic> _productNameContext = {
    'display_default_code': false,
  };

  /// Every word typed must match the product's name or one of its variant
  /// values, so "screens black" finds the Black variants of "Screens".
  List<dynamic> _queryDomain(String query) {
    final words = query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return [
      for (final word in words) ...[
        '|',
        ['name', 'ilike', word],
        ['product_template_variant_value_ids.name', 'ilike', word],
      ],
    ];
  }

  /// Domain for products that can be added as FSM material: sellable, active,
  /// and either consumable or a manually delivered service. Matches the domain
  /// used by Odoo's `action_fsm_view_material`: consumable products OR
  /// (service + delivery invoicing + manual `service_type`).
  List<dynamic> _eligibleDomain() => [
    ['sale_ok', '=', true],
    ['active', '=', true],
    '|',
    ['type', '=', 'consu'],
    '&',
    '&',
    ['type', '=', 'service'],
    ['invoice_policy', '=', 'delivery'],
    ['service_type', '=', 'manual'],
  ];

  /// Odoo 20 only: the same extra limits Odoo's own material list applies --
  /// products of the visit's company (or shared ones), and never the travel
  /// fee product (that one has its own button).
  Future<List<dynamic>> _planningMaterialLimits() async {
    if (!await FsmGateway.isPlanning()) return const [];
    final out = <dynamic>[];
    try {
      final companyId = await OdooSessionManager.getSelectedCompanyId();
      if (companyId != null) {
        out.add([
          'company_id',
          'in',
          [companyId, false],
        ]);
      }
      final travel = await _cachedTravelConfig();
      if (travel != null) out.add(['id', '!=', travel.productId]);
    } catch (_) {}
    return out;
  }

  /// The travel setup rarely changes: avoid two extra requests per keystroke.
  static TravelFeeConfig? _travelCacheValue;
  /// Company the cached travel setup belongs to.
  static int? _travelCacheCompany;
  /// When the travel setup was cached; entries expire after 10 minutes.
  static DateTime? _travelCacheAt;

  /// Returns the travel fee setup for the selected company, reusing a cached copy for 10 minutes.
  Future<TravelFeeConfig?> _cachedTravelConfig() async {
    final company = await OdooSessionManager.getSelectedCompanyId();
    final at = _travelCacheAt;
    if (at != null &&
        _travelCacheCompany == company &&
        DateTime.now().difference(at) < const Duration(minutes: 10)) {
      return _travelCacheValue;
    }
    final cfg = await fetchTravelFeeConfig();
    _travelCacheValue = cfg;
    _travelCacheCompany = company;
    _travelCacheAt = DateTime.now();
    return cfg;
  }

  /// Searches eligible products for the typeahead (up to 20, by name).
  ///
  /// Returns an empty list on any error.
  Future<List<ProductSuggestion>> searchProducts(String query) async {
    try {
      final domain = [
        ..._eligibleDomain(),
        ...await _planningMaterialLimits(),
        ..._queryDomain(query),
      ];
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['id', 'name', 'display_name', 'list_price', 'uom_id'],
          'limit': 20,
          'order': 'name asc, id asc',
          'context': _productNameContext,
        },
      });
      if (result is! List) return [];
      return result
          .whereType<Map<String, dynamic>>()
          .map(ProductSuggestion.fromMap)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Looks a scanned [code] up in Odoo by exact barcode (falling back to
  /// the internal reference). Returns null when no usable product matches.
  /// Throws if the lookup itself fails, so callers can tell "not found"
  /// apart from "couldn't check".
  Future<ProductSuggestion?> findByBarcode(String code) async {
    final value = code.trim();
    if (value.isEmpty) return null;
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          ..._eligibleDomain(),
          ...await _planningMaterialLimits(),
          '|',
          ['barcode', '=', value],
          ['default_code', '=', value],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name', 'display_name', 'list_price', 'uom_id'],
        'limit': 1,
        'context': _productNameContext,
      },
    });
    if (result is! List || result.isEmpty) return null;
    final row = result.first;
    return row is Map<String, dynamic> ? ProductSuggestion.fromMap(row) : null;
  }

  /// Adds a new product line to the task's sale order.
  /// Returns the new line id or null on failure.
  Future<int?> addLine({
    required int taskId,
    required int productId,
    required double qty,
    required double priceUnit,
  }) async {
    if (await FsmGateway.isPlanning()) {
      return _addLinePlanning(
        slotId: taskId,
        productId: productId,
        qty: qty,
        priceUnit: priceUnit,
      );
    }
    try {
      // Pin one explicit company context for every call in this method —
      // must match what fetchLines() uses, otherwise the order/line just
      // created here can be invisible to the very next read.
      final companyId = await OdooSessionManager.getSelectedCompanyId();
      final allowedCompanyIds = companyId != null ? [companyId] : null;

      // Read sale_order_id and project_id from the task
      final taskRes = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'project.task',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', taskId],
            ],
          ],
          'kwargs': {'limit': 1},
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (taskRes is! List || taskRes.isEmpty) return null;

      final rawOrder = taskRes.first['sale_order_id'];
      int? orderId = (rawOrder is List && rawOrder.isNotEmpty)
          ? (rawOrder[0] as num).toInt()
          : null;

      // No sale order yet — create one and link it to the task
      if (orderId == null) {
        final rawPartner = taskRes.first['partner_id'];
        final int? partnerId = (rawPartner is List && rawPartner.isNotEmpty)
            ? (rawPartner[0] as num).toInt()
            : null;
        if (partnerId == null) {
          return null;
        }

        final rawProject = taskRes.first['project_id'];
        final int? projectIdForOrder =
            (rawProject is List && rawProject.isNotEmpty)
            ? (rawProject[0] as num).toInt()
            : null;

        final soVals = <String, dynamic>{'partner_id': partnerId};
        if (projectIdForOrder != null) soVals['project_id'] = projectIdForOrder;

        final newOrderId = await OdooSessionManager.callKwWithCompany(
          {
            'model': 'sale.order',
            'method': 'create',
            'args': [soVals],
            'kwargs': {},
          },
          companyId: companyId,
          allowedCompanyIds: allowedCompanyIds,
        );
        orderId = (newOrderId as num?)?.toInt();
        if (orderId == null) return null;

        // Link the new sale order back to the task
        await OdooSessionManager.callKwWithCompany(
          {
            'model': 'project.task',
            'method': 'write',
            'args': [
              [taskId],
              {'sale_order_id': orderId},
            ],
            'kwargs': {},
          },
          companyId: companyId,
          allowedCompanyIds: allowedCompanyIds,
        );
      }

      final rawProject = taskRes.first['project_id'];
      final int? projectId = (rawProject is List && rawProject.isNotEmpty)
          ? (rawProject[0] as num).toInt()
          : null;

      final vals = <String, dynamic>{
        'product_id': productId,
        'product_uom_qty': qty,
        'price_unit': priceUnit,
        'task_id': taskId,
        'order_id': orderId,
        'project_id': projectId,
      }..removeWhere((_, v) => v == null);

      final newId = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'sale.order.line',
          'method': 'create',
          'args': [vals],
          'kwargs': {},
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      return (newId as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  /// Odoo 20 Planning: same create-the-sale-order-if-needed flow as
  /// [addLine], but off `planning.slot` instead of `project.task`, linking
  /// the new line via `planning_slot_id` instead of `task_id`. A slot has
  /// no `project_id` to carry over -- the sale order just gets the
  /// customer.
  Future<int?> _addLinePlanning({
    required int slotId,
    required int productId,
    required double qty,
    required double priceUnit,
  }) async {
    try {
      final slotFields = await FsmGateway.slotFieldNames();
      final companyId = await OdooSessionManager.getSelectedCompanyId();
      final allowedCompanyIds = companyId != null ? [companyId] : null;

      final slotRes = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'planning.slot',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', slotId],
            ],
          ],
          'kwargs': {
            'fields': [
              'sale_order_id',
              'partner_id',
              if (slotFields.contains('under_warranty')) 'under_warranty',
            ],
            'limit': 1,
          },
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      if (slotRes is! List || slotRes.isEmpty) return null;

      final rawOrder = slotRes.first['sale_order_id'];
      int? orderId = (rawOrder is List && rawOrder.isNotEmpty)
          ? (rawOrder[0] as num).toInt()
          : null;

      if (orderId == null) {
        final rawPartner = slotRes.first['partner_id'];
        final int? partnerId = (rawPartner is List && rawPartner.isNotEmpty)
            ? (rawPartner[0] as num).toInt()
            : null;
        if (partnerId == null) return null;

        final newOrderId = await OdooSessionManager.callKwWithCompany(
          {
            'model': 'sale.order',
            'method': 'create',
            'args': [
              {'partner_id': partnerId},
            ],
            'kwargs': {},
          },
          companyId: companyId,
          allowedCompanyIds: allowedCompanyIds,
        );
        orderId = (newOrderId as num?)?.toInt();
        if (orderId == null) return null;

        await OdooSessionManager.callKwWithCompany(
          {
            'model': 'planning.slot',
            'method': 'write',
            'args': [
              [slotId],
              {'sale_order_id': orderId},
            ],
            'kwargs': {},
          },
          companyId: companyId,
          allowedCompanyIds: allowedCompanyIds,
        );
      }

      // Same rule as Odoo 20's own product catalog: a visit under warranty
      // is not billed for materials, so the line is created at price 0
      // (the quantity still counts, and stock still moves).
      final underWarranty = slotRes.first['under_warranty'] == true;

      final vals = <String, dynamic>{
        'product_id': productId,
        'product_uom_qty': qty,
        'price_unit': underWarranty ? 0.0 : priceUnit,
        'planning_slot_id': slotId,
        'order_id': orderId,
      };

      final newId = await OdooSessionManager.callKwWithCompany(
        {
          'model': 'sale.order.line',
          'method': 'create',
          'args': [vals],
          'kwargs': {},
        },
        companyId: companyId,
        allowedCompanyIds: allowedCompanyIds,
      );
      return (newId as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  /// Updates qty and price on an existing line.
  Future<bool> updateLine({
    required int lineId,
    required double qty,
    required double priceUnit,
  }) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        'model': 'sale.order.line',
        'method': 'write',
        'args': [
          [lineId],
          {'product_uom_qty': qty, 'price_unit': priceUnit},
        ],
        'kwargs': {},
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes a product line.
  /// Sets qty to 0 first (Odoo FSM catalog pattern) then attempts unlink.
  /// On confirmed orders, setting qty=0 is sufficient — Odoo removes the line.
  Future<bool> deleteLine(int lineId) async {
    try {
      // Set qty to 0 — triggers Odoo's own cleanup of stock moves
      await OdooSessionManager.callKwWithCompany({
        'model': 'sale.order.line',
        'method': 'write',
        'args': [
          [lineId],
          {'product_uom_qty': 0},
        ],
        'kwargs': {},
      });

      // Attempt hard delete; ignore error if Odoo already removed it or disallows it
      try {
        await OdooSessionManager.callKwWithCompany({
          'model': 'sale.order.line',
          'method': 'unlink',
          'args': [
            [lineId],
          ],
          'kwargs': {},
        });
      } catch (_) {
        // Line may have been auto-removed by qty=0 write or order is locked — that's fine
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
