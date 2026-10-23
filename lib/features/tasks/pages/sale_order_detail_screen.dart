import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../model/sale_order_model.dart';
import '../services/sale_order_service.dart';
import 'task_sale_orders_screen.dart' show StateChip, formatOrderDate, saleOrderStateColor;
import '../../../shared/widgets/animations/animations.dart';

/// One sale order: header details, its lines, and the totals.
class SaleOrderDetailScreen extends StatefulWidget {
  final SaleOrderSummary order;
  const SaleOrderDetailScreen({super.key, required this.order});

  @override
  State<SaleOrderDetailScreen> createState() => _SaleOrderDetailScreenState();
}

class _SaleOrderDetailScreenState extends State<SaleOrderDetailScreen> {
  final _service = SaleOrderService();
  List<SaleOrderLine> _lines = [];
  bool _loading = true;
  String? _error;

  SaleOrderSummary get _o => widget.order;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final lines = await _service.fetchLines(_o);
      if (!mounted) return;
      setState(() {
        _lines = lines;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _loading = false;
      });
    }
  }

  String _qty(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black87;

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: fg,
            size: 22,
          ),
        ),
        title: Text(
          _o.name,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg),
        ),
      ),
      body: SafeArea(top: false, child: RefreshIndicator(
        color: primaryColor,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            FadeSlideIn(child: _headerCard(isDark)),
            const SizedBox(height: 18),
            Text(
              'ORDER LINES',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: isDark ? Colors.white60 : const Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 10),
            SmoothSwitcher(
              stateKey: _loading ? 'loading' : (_error != null ? 'error' : 'lines'),
              child: _linesSection(isDark),
            ),
            const SizedBox(height: 18),
            FadeSlideIn(index: 2, child: _totalsCard(isDark)),
          ],
        ),
      )),
    );
  }

  BoxDecoration _cardDeco(bool isDark) => BoxDecoration(
    color: isDark ? AppColors.cardDark : Colors.white,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFE5E7EB)),
  );

  Widget _infoRow(String label, String value, bool isDark) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDeco(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _o.customer.isEmpty ? _o.name : _o.customer,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              StateChip(
                label: _o.stateLabel,
                color: saleOrderStateColor(_o.state),
              ),
            ],
          ),
          _infoRow('Order Date', formatOrderDate(_o.dateOrder), isDark),
          _infoRow('Expiration', formatOrderDate(_o.validityDate), isDark),
          _infoRow('Salesperson', _o.salesperson, isDark),
          _infoRow('Reference', _o.customerRef, isDark),
          _infoRow('Invoice Status', _o.invoiceStatusLabel, isDark),
        ],
      ),
    );
  }

  Widget _linesSection(bool isDark) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator(color: primaryColor)),
      );
    }
    if (_error != null) {
      return CommonErrorWidget(
        title: 'Failed to Load Lines',
        message: _error!,
        onRetry: _load,
      );
    }
    if (_lines.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: _cardDeco(isDark),
        child: Center(
          child: Text(
            'This order has no lines.',
            style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
          ),
        ),
      );
    }
    return Container(
      decoration: _cardDeco(isDark),
      child: Column(
        children: [
          for (var i = 0; i < _lines.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                color: isDark ? Colors.white12 : const Color(0xFFEFEFF2),
              ),
            _lineTile(_lines[i], isDark),
          ],
        ],
      ),
    );
  }

  Widget _lineTile(SaleOrderLine l, bool isDark) {
    final fg = isDark ? Colors.white : Colors.black87;
    final muted = isDark ? Colors.white54 : Colors.black54;

    if (l.isSection) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        color: isDark ? Colors.white10 : const Color(0xFFF8FAFC),
        child: Text(
          l.name,
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: fg),
        ),
      );
    }
    if (l.isNote) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          l.name,
          style: TextStyle(
            fontSize: 13,
            fontStyle: FontStyle.italic,
            color: muted,
          ),
        ),
      );
    }

    final title = l.productName.isNotEmpty ? l.productName : l.name;
    final qtyLine = StringBuffer('${_qty(l.qty)} × ${_o.money(l.priceUnit)}');
    if (l.discount > 0) qtyLine.write('  (-${_qty(l.discount)}%)');
    final extras = <String>[
      if (l.qtyDelivered > 0) 'Delivered ${_qty(l.qtyDelivered)}',
      if (l.qtyInvoiced > 0) 'Invoiced ${_qty(l.qtyInvoiced)}',
    ];

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  qtyLine.toString(),
                  style: TextStyle(fontSize: 12.5, color: muted),
                ),
                if (extras.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    extras.join('  ·  '),
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            _o.money(l.subtotal),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg),
          ),
        ],
      ),
    );
  }

  Widget _totalRow(String label, String value, bool isDark, {bool big = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: big ? 15 : 13.5,
              fontWeight: big ? FontWeight.w700 : FontWeight.w500,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontSize: big ? 18 : 14,
              fontWeight: big ? FontWeight.w800 : FontWeight.w600,
              color: big
                  ? primaryColor
                  : (isDark ? Colors.white : Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalsCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDeco(isDark),
      child: Column(
        children: [
          _totalRow('Untaxed Amount', _o.money(_o.amountUntaxed), isDark),
          _totalRow('Taxes', _o.money(_o.amountTax), isDark),
          Divider(
            height: 20,
            color: isDark ? Colors.white12 : const Color(0xFFEFEFF2),
          ),
          _totalRow('Total', _o.money(_o.amountTotal), isDark, big: true),
        ],
      ),
    );
  }
}
