import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../model/sale_order_model.dart';
import '../services/sale_order_service.dart';
import 'sale_order_detail_screen.dart';
import '../../../shared/widgets/animations/animations.dart';

/// Colour for a sale order's state chip.
Color saleOrderStateColor(String state) => switch (state) {
  'sale' => AppColors.statusGreen,
  'sent' => AppColors.statusBlue,
  'cancel' => AppColors.statusRed,
  _ => AppColors.statusGrey,
};

/// "Oct 16, 2026" from an Odoo datetime/date string ('' if unparseable).
String formatOrderDate(String raw) {
  if (raw.isEmpty) return '';
  final parsed = DateTime.tryParse(raw.contains('T') ? raw : raw.replaceFirst(' ', 'T'));
  if (parsed == null) return raw;
  // Odoo sends datetimes in UTC; plain dates have no time part.
  final d = raw.length > 10 ? DateTime.utc(
    parsed.year, parsed.month, parsed.day, parsed.hour, parsed.minute, parsed.second,
  ).toLocal() : parsed;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

/// Small rounded chip showing a state [label] tinted with [color].
class StateChip extends StatelessWidget {
  final String label;
  final Color color;
  const StateChip({super.key, required this.label, required this.color});

  /// Builds the app bar (title plus task name) and the animated loading/error/empty/list body.
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// The sale orders linked to one task / visit. Tapping one opens its detail.
class TaskSaleOrdersScreen extends StatefulWidget {
  /// Id of the task (Odoo 17-19) or visit (Odoo 20) whose sale orders are listed.
  final int taskId;
  /// Name of the task or visit, shown under the screen title.
  final String taskName;

  const TaskSaleOrdersScreen({
    super.key,
    required this.taskId,
    required this.taskName,
  });

  @override
  State<TaskSaleOrdersScreen> createState() => _TaskSaleOrdersScreenState();
}

/// State for [TaskSaleOrdersScreen]; owns the loading, error and loaded order list.
class _TaskSaleOrdersScreenState extends State<TaskSaleOrdersScreen> {
  final _service = SaleOrderService();
  List<SaleOrderSummary> _orders = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Fetches the linked sale orders, updating the loading/error state.
  ///
  /// Also used as the retry and pull-to-refresh action.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await _service.fetchLinkedOrders(widget.taskId);
      if (!mounted) return;
      setState(() {
        _orders = orders;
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
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sale Orders',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
            Text(
              widget.taskName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(top: false, child: SmoothSwitcher(
        stateKey: _loading
            ? 'loading'
            : _error != null
            ? 'error'
            : _orders.isEmpty
            ? 'empty'
            : 'list',
        child: _body(isDark),
      )),
    );
  }

  /// Returns the content for the current state: loader, error with retry, empty message
  /// or the list of order cards (all pull-to-refresh capable except the loader).
  Widget _body(bool isDark) {
    if (_loading) {
      return const Center(child: MoboLoader(color: primaryColor));
    }
    if (_error != null) {
      return CommonErrorWidget(
        title: 'Failed to Load Sale Orders',
        message: _error!,
        onRetry: _load,
      );
    }
    if (_orders.isEmpty) {
      return RefreshIndicator(
        color: primaryColor,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: MediaQuery.of(context).size.height * 0.25),
            Center(
              child: Text(
                'No sale orders linked to this task.',
                style: TextStyle(
                  fontSize: 15,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: primaryColor,
      onRefresh: _load,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _orders.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => FadeSlideIn(
          index: i,
          child: PressableScale(
            child: _OrderCard(
              order: _orders[i],
              isDark: isDark,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SaleOrderDetailScreen(order: _orders[i]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tappable card summarising one sale order: number, state, customer, date and total.
class _OrderCard extends StatelessWidget {
  final SaleOrderSummary order;
  final bool isDark;
  final VoidCallback onTap;
  const _OrderCard({
    required this.order,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final muted = isDark ? Colors.white54 : Colors.black54;
    final date = formatOrderDate(order.dateOrder);
    return Material(
      color: isDark ? AppColors.cardDark : Colors.white,
      borderRadius: BorderRadius.circular(16),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? Colors.white12 : const Color(0xFFE5E7EB),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      order.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: primaryColor,
                      ),
                    ),
                  ),
                  StateChip(
                    label: order.stateLabel,
                    color: saleOrderStateColor(order.state),
                  ),
                ],
              ),
              if (order.customer.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  order.customer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  if (date.isNotEmpty) ...[
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedCalendar03,
                      color: muted,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Text(date, style: TextStyle(fontSize: 12.5, color: muted)),
                  ],
                  const Spacer(),
                  Text(
                    order.money(order.amountTotal),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(width: 6),
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowRight01,
                    color: muted,
                    size: 18,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
