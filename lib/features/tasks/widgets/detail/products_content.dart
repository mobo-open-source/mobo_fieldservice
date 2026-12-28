import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../../shared/widgets/sheets/task_form_sheet_shell.dart';
import 'package:shimmer/shimmer.dart';
import '../../../../core/const/app_colors.dart';
import '../../../../core/services/device_user_agent.dart';
import '../../../../core/services/odoo_session_manager.dart';
import '../../../../core/services/fsm_gateway.dart';
import '../../model/task_model.dart';
import '../../model/task_product_model.dart';
import '../../services/task_product_service.dart';
import 'shimmer_bone.dart';
import '../../../../shared/widgets/animations/animations.dart';
import '../../../../shared/widgets/scanner/barcode_scanner_screen.dart';
import 'task_section_widgets.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/product_typeahead_field.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';

/// Body of the task detail "Products" tab.
/// Lists the materials (product lines) added to the task or visit with editable
/// quantities and delete actions, and offers adding products and, on Odoo 20, a travel fee.
class ProductsContent extends StatefulWidget {
  /// Task (or planning shift) whose product lines are listed.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;

  const ProductsContent({
    super.key,
    required this.task,
    required this.isDark,
  });

  @override
  State<ProductsContent> createState() => _ProductsContentState();
}

/// State for [ProductsContent]: owns the loaded lines, travel-fee configuration and reload logic.
class _ProductsContentState extends State<ProductsContent> {
  /// Service used to read and write product lines.
  final _service = TaskProductService();
  /// Product lines of the task, or null until loaded.
  List<TaskProductLine>? _lines;
  /// True while the lines are loading (shows the skeleton).
  bool _loading = true;
  /// Error message when loading failed, otherwise null.
  String? _error;
  /// Travel-fee product configuration, or null when travel fees are not set up.
  TravelFeeConfig? _travel;
  /// Currency symbol prefixed to money amounts.
  String _currency = '';

  @override
  void initState() {
    super.initState();
    _load();
    _loadTravel();
  }

  /// Loads the travel-fee configuration and currency symbol; leaves the travel section hidden when not configured.
  Future<void> _loadTravel() async {
    final cfg = await _service.fetchTravelFeeConfig();
    if (cfg == null) return;
    final symbol = await _service.fetchCurrencySymbol();
    if (mounted) {
      setState(() {
        _travel = cfg;
        _currency = symbol;
      });
    }
  }

  /// Opens the travel-fee sheet unless the fee is already on the task, and reloads the lines after it was added.
  Future<void> _showTravelFeeSheet() async {
    final cfg = _travel;
    if (cfg == null) return;
    if ((_lines ?? []).any((l) => l.productId == cfg.productId)) {
      CustomSnackbar.showInfo(context, 'The travel fee is already added.');
      return;
    }
    final added = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TravelFeeSheet(
        isDark: widget.isDark,
        service: _service,
        slotId: widget.task.id,
        config: cfg,
        currency: _currency,
      ),
    );
    if (added == true) await _load(silent: true);
  }

  /// [silent] keeps the current list on screen (no shimmer) while reloading,
  /// so a row that was just added / removed can animate in / out.
  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() { _loading = true; _error = null; });
    try {
      final lines = await _service.fetchLines(widget.task.id);
      if (mounted) setState(() { _lines = lines; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Failed to load products'; _loading = false; });
    }
  }

  /// Opens the Add Product sheet and reloads the lines silently if a product was added.
  Future<void> _showAddSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProductBottomSheet(
        isDark: widget.isDark,
        service: _service,
        taskId: widget.task.id,
        underWarranty:
            FsmGateway.isPlanningCached && widget.task.underWarranty,
      ),
    );
    if (added == true) _load(silent: true);
  }

  /// Asks for confirmation, then removes [line] from the task and reloads the list.
  Future<void> _deleteLine(TaskProductLine line) async {

    final confirm = await CommonDialog.confirm(
      context,
      title: 'Remove Product',
      message: 'Remove "${line.productName}" from this task?',
      confirmText: 'Remove',
      cancelText: 'Cancel',
      destructive: true,
      icon: HugeIcons.strokeRoundedDelete02,
    );
    if (confirm != true || !mounted) return;
    final ok = await _service.deleteLine(line.id);
    if (!mounted) return;
    if (ok) {
      _load(silent: true);
      CustomSnackbar.showSuccess(context, 'Product removed');
    } else {
      CustomSnackbar.showError(context, 'Failed to remove product');
    }
  }

  @override
  /// Builds the add header, then the product table (or empty card) and the travel-fee section.
  /// Shows a skeleton while loading and a retry view when loading failed.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;

    if (_loading) return _ProductsShimmer(isDark: isDark);

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 40, color: isDark ? Colors.white38 : Colors.black26),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: isDark ? Colors.white54 : Colors.black54),
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _load,
                style: OutlinedButton.styleFrom(
                  foregroundColor: primaryColor,
                  side: BorderSide(color: primaryColor.withValues(alpha: 0.6)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    // The travel fee is an ordinary row in the table once added (remove it
    // there like any product); the card below only offers to add it.
    final lines = _lines ?? [];
    final travelId = _travel?.productId;
    final hasTravelFee =
        travelId != null && lines.any((l) => l.productId == travelId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TaskAddHeader(
          title: 'Products',
          itemCount: lines.length,
          addLabel: 'Add Product',
          onAdd: _showAddSheet,
          isDark: isDark,
        ),

        // ── Empty state / table (height + content change smoothly) ──
        SmoothSize(
          stateKey: lines.isEmpty,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
        if (lines.isEmpty)
          TaskEmptyCard(
            icon: HugeIcons.strokeRoundedPackage,
            title: 'No Products Added',
            subtitle: 'No products have been added to this task.',
            isDark: isDark,
          )
        else ...[
          // ── Table ──────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: _ProductTable(
              lines: lines,
              fixedQtyProductId: _travel?.productId,
              isDark: isDark,
              onDelete: _deleteLine,
              onQtyChanged: (lineId, qty) => _service.updateLine(
                lineId: lineId,
                qty: qty,
                // Like Odoo 20: changing a quantity on a visit under warranty
                // keeps the line at price 0.
                priceUnit:
                    (FsmGateway.isPlanningCached && widget.task.underWarranty)
                    ? 0.0
                    : lines.firstWhere((l) => l.id == lineId).priceUnit,
              ),
            ),
          ),
          const SizedBox(height: 20),
        ],
            ],
          ),
        ),

        // ── Travel fee (Odoo 20) ────────────────────────────────────
        SmoothSize(
          stateKey: hasTravelFee
              ? 'added'
              : widget.task.underWarranty
              ? 'warranty'
              : 'add',
          child: _travelSection(isDark, hasTravelFee),
        ),
      ],
    );
  }

  /// Formats [v] with two decimals prefixed by the currency symbol.
  String _money(double v) => '$_currency${v.toStringAsFixed(2)}';

  /// The travel-fee entry point: an "Add" card, or an info note when the
  /// visit is under warranty. Hidden when travel fees aren't set up, the fee
  /// is already in the table, or the visit is completed.
  Widget _travelSection(bool isDark, bool alreadyAdded) {
    final cfg = _travel;
    if (cfg == null) return const SizedBox.shrink();
    // Already in the table, or the visit is done: nothing to offer.
    if (alreadyAdded || widget.task.stageId == 4) {
      return const SizedBox.shrink();
    }

    final fg = isDark ? Colors.white : Colors.black87;
    final muted = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final border = isDark ? Colors.white12 : const Color(0xFFE5E7EB);

    Widget card({
      required Widget leading,
      required String title,
      required String subtitle,
      Widget? trailing,
      VoidCallback? onTap,
      Color? tint,
    }) {
      final tile = Material(
          color: tint ?? (isDark ? AppColors.cardDark : Colors.white),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 12.5, color: muted),
                        ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        );
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        // Only the tappable "Add" card gets the soft press effect.
        child: onTap == null ? tile : PressableScale(child: tile),
      );
    }

    Widget badge(List<List<dynamic>> icon, Color color) => Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.12),
      ),
      child: Center(child: HugeIcon(icon: icon, color: color, size: 20)),
    );

    // Under warranty: nothing to add.
    if (widget.task.underWarranty) {
      return card(
        leading: badge(HugeIcons.strokeRoundedCheckmarkBadge01, AppColors.statusBlue),
        title: 'Under warranty',
        subtitle: 'Travel fees are not charged for this visit.',
        tint: AppColors.statusBlue.withValues(alpha: isDark ? 0.10 : 0.06),
      );
    }

    // Nothing added yet.
    return card(
      leading: badge(HugeIcons.strokeRoundedCar01, primaryColor),
      title: 'Add travel fee',
      subtitle: cfg.perDistance
          ? '${_money(cfg.unitPrice)} per km'
          : 'Fixed fee  ·  ${_money(cfg.unitPrice)}',
      trailing: const HugeIcon(
        icon: HugeIcons.strokeRoundedAdd01,
        color: primaryColor,
        size: 22,
      ),
      onTap: _showTravelFeeSheet,
    );
  }

}

// ── Table ──────────────────────────────────────────────────────────────────────

/// Bordered table listing product lines with a header row and one [_ProductRow] per line.
class _ProductTable extends StatelessWidget {
  /// Lines to display, in order.
  final List<TaskProductLine> lines;

  /// Rows for this product (the travel fee) show their quantity as plain
  /// text: it can be removed, but its quantity can't be changed.
  final int? fixedQtyProductId;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Called with the line whose delete icon was tapped.
  final ValueChanged<TaskProductLine> onDelete;
  /// Persists a new quantity for a line; resolves to false when saving failed.
  final Future<bool> Function(int lineId, double qty) onQtyChanged;

  const _ProductTable({
    required this.lines,
    this.fixedQtyProductId,
    required this.isDark,
    required this.onDelete,
    required this.onQtyChanged,
  });

  @override
  /// Builds the header row followed by the rows separated by dividers; new rows fade in.
  Widget build(BuildContext context) {
    final headerBg = isDark ? AppColors.elevatedDark : const Color(0xFFF8F9FA);
    final borderColor = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final headerStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: isDark ? Colors.white70 : Colors.grey[700],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            // Header
            Container(
              color: headerBg,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(flex: 5, child: Text('Product', style: headerStyle)),
                  Expanded(flex: 4, child: Text('Qty', style: headerStyle, textAlign: TextAlign.center)),
                  Expanded(flex: 3, child: Text('Subtotal', style: headerStyle, textAlign: TextAlign.center)),
                  const SizedBox(width: 32),
                ],
              ),
            ),
            Divider(height: 1, color: borderColor),
            ...lines.asMap().entries.map((e) {
              final i = e.key;
              final line = e.value;
              final isLast = i == lines.length - 1;
              return Column(
                key: ValueKey(line.id),
                children: [
                  // A newly added row (e.g. the travel fee) slides in; rows
                  // already on screen keep their state and don't replay.
                  FadeSlideIn(
                    maxAnimated: 1,
                    offset: 10,
                    child: _ProductRow(
                    line: line,
                    isDark: isDark,
                    fixedQty: line.productId == fixedQtyProductId,
                    onDelete: () => onDelete(line),
                    onQtyChanged: (qty) => onQtyChanged(line.id, qty),
                  ),
                  ),
                  if (!isLast) Divider(height: 1, color: borderColor),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// One product line: name, quantity stepper (or fixed quantity), subtotal and delete icon.
class _ProductRow extends StatefulWidget {
  /// Product line shown in this row.
  final TaskProductLine line;
  /// Whether the dark theme colours are used.
  final bool isDark;

  /// No quantity stepper: show the quantity as text (travel fee).
  final bool fixedQty;
  /// Called when the delete icon is tapped.
  final VoidCallback onDelete;
  /// Persists a new quantity for this line; resolves to false when saving failed.
  final Future<bool> Function(double qty) onQtyChanged;

  const _ProductRow({
    required this.line,
    required this.isDark,
    this.fixedQty = false,
    required this.onDelete,
    required this.onQtyChanged,
  });

  @override
  State<_ProductRow> createState() => _ProductRowState();
}

/// State for [_ProductRow]: keeps the optimistic quantity while it is saved.
class _ProductRowState extends State<_ProductRow> {
  /// Quantity currently displayed (updated optimistically, reverted if saving fails).
  late double _qty;
  /// True while a quantity change is being saved (shows a spinner).
  bool _updating = false;

  @override
  void initState() {
    super.initState();
    _qty = widget.line.qty;
  }

  /// Changes the quantity by [delta] (minimum 1) and saves it.
  /// The new value is shown immediately and reverted if the server rejects it.
  Future<void> _changeQty(double delta) async {
    final newQty = _qty + delta;
    if (newQty < 1) return; // minimum qty is 1
    setState(() { _qty = newQty; _updating = true; });
    final ok = await widget.onQtyChanged(newQty);
    if (mounted) setState(() => _updating = false);
    if (!ok && mounted) {
      setState(() => _qty = widget.line.qty); // revert on failure
    }
  }

  @override
  /// Builds the row; the subtotal is computed locally as quantity times unit price.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final line = widget.line;
    final borderColor = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final subtotal = _qty * line.priceUnit;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          // Product name + uom
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.productName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.fixedQty)
                  Text(
                    'Travel fee',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: primaryColor.withValues(alpha: 0.85),
                    ),
                  )
                else if (line.uomName.isNotEmpty)
                  Text(
                    line.uomName,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
              ],
            ),
          ),
          // Qty stepper
          Expanded(
            flex: 4,
            child: widget.fixedQty
                ? Center(
                    child: Text(
                      _fmtNum(_qty),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  )
                : _updating
                ? const Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: MoboLoader(color: primaryColor),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StepBtn(
                        icon: Icons.remove,
                        enabled: _qty > 1,
                        isDark: isDark,
                        borderColor: borderColor,
                        onTap: () => _changeQty(-1),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          _fmtNum(_qty),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      _StepBtn(
                        icon: Icons.add,
                        enabled: true,
                        isDark: isDark,
                        borderColor: borderColor,
                        onTap: () => _changeQty(1),
                      ),
                    ],
                  ),
          ),
          // Subtotal
          Expanded(
            flex: 3,
            child: Text(
              subtotal.toStringAsFixed(2),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          // Delete
          InkWell(
            onTap: widget.onDelete,
            borderRadius: BorderRadius.circular(6),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedDelete02,
                size: 20,
                color: AppColors.statusRed,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Formats [v] without decimals when it is a whole number, otherwise with two.
  String _fmtNum(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
}

/// Small square plus/minus button used in the quantity stepper.
class _StepBtn extends StatelessWidget {
  /// Icon shown in the button.
  final IconData icon;
  /// Whether the button reacts to taps; disabled buttons are drawn muted.
  final bool enabled;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Border colour of the button.
  final Color borderColor;
  /// Called when an enabled button is tapped.
  final VoidCallback onTap;

  const _StepBtn({
    required this.icon,
    required this.enabled,
    required this.isDark,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: enabled
              ? primaryColor
              : (isDark ? AppColors.cardDark : const Color(0xFFF8F8F8)),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor),
        ),
        child: Icon(
          icon,
          size: 14,
          color: enabled
              ? Colors.white
              : (isDark ? Colors.white24 : Colors.black12),
        ),
      ),
    );
  }
}

// ── Add / Edit bottom sheet ────────────────────────────────────────────────────

/// Bottom sheet form to add a product line: product search or barcode scan, quantity and a price preview.
class _ProductBottomSheet extends StatefulWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Service used to search products and create the line.
  final TaskProductService service;
  /// Task (or shift) the product line is added to.
  final int taskId;

  /// Odoo 20: the visit is under warranty, so materials are added at price 0.
  final bool underWarranty;

  const _ProductBottomSheet({
    required this.isDark,
    required this.service,
    required this.taskId,
    this.underWarranty = false,
  });

  @override
  State<_ProductBottomSheet> createState() => _ProductBottomSheetState();
}

/// State for [_ProductBottomSheet]: selected product, quantity and scan status.
class _ProductBottomSheetState extends State<_ProductBottomSheet> {
  /// Controller for the quantity field (starts at 1).
  final _qtyCtrl = TextEditingController();

  /// Product currently chosen, or null.
  ProductSuggestion? _selectedProduct;
  /// True while the line is being created.
  bool _saving = false;
  /// True while a scanned barcode is being looked up.
  bool _scanning = false;
  /// Message shown when a scanned barcode matches no product or the lookup failed.
  String? _scanMessage; // shown when a scanned code finds nothing
  /// List price of the selected product, sent as the line's unit price.
  double _price = 0.0;
  /// Odoo server base URL (no trailing slash), used to build product image URLs.
  String _serverUrl = '';
  /// Session id sent as a cookie when loading product images.
  String _sessionCookie = '';
  /// Currency symbol prefixed to money amounts.
  String _currency = '';

  @override
  void initState() {
    super.initState();
    _qtyCtrl.text = '1';
    _initSession();
    widget.service.fetchCurrencySymbol().then((v) {
      if (mounted) setState(() => _currency = v);
    });
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  /// Reads the current session so product images can be loaded with authentication.
  Future<void> _initSession() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (!mounted) return;
    if (session != null) {
      setState(() {
        _serverUrl = session.serverUrl.trimRight().replaceAll(RegExp(r'/$'), '');
        _sessionCookie = session.sessionId;
      });
    }
  }

  /// Returns the URL of the thumbnail of product [id].
  String _productImageUrl(int id) => '$_serverUrl/web/image/product.product/$id/image_128';
  /// HTTP headers (session cookie) required to fetch product images.
  Map<String, String> get _imageHeaders => _sessionCookie.isNotEmpty
      ? {
          'Cookie': 'session_id=$_sessionCookie',
          ...OdooSessionManager.skipSessionRotationHeader,
          'User-Agent': DeviceUserAgent.value,
        }
      : {};

  /// Quantity typed in the field, or 0 when it is empty or not a number.
  double get _qty => double.tryParse(_qtyCtrl.text.trim()) ?? 0;

  /// Formats [v] without decimals when it is a whole number.
  String _fmtQty(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  /// Adds [delta] to the quantity, clamped between 0 and 99999, and updates the field.
  void _stepQty(double delta) {
    final next = (_qty + delta).clamp(0, 99999).toDouble();
    setState(() => _qtyCtrl.text = _fmtQty(next));
  }

  /// Opens the barcode scanner and selects the product matching the scanned code.
  /// Shows a message when no product matches or the lookup fails.
  Future<void> _scan() async {
    if (_scanning) return;
    FocusScope.of(context).unfocus();
    final code = await BarcodeScannerScreen.scan(context);
    if (code == null || !mounted) return;

    setState(() {
      _scanning = true;
      _scanMessage = null;
    });
    try {
      final product = await widget.service.findByBarcode(code);
      if (!mounted) return;
      setState(() {
        _scanning = false;
        if (product != null) {
          _selectedProduct = product;
          _price = product.listPrice;
        } else {
          _scanMessage = 'No products found for "$code"';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _scanMessage = 'Could not check "$code". Please try again.';
      });
    }
  }

  /// Validates the selection and quantity, then creates the product line.
  /// Closes the sheet with `true` on success, otherwise shows an error snackbar.
  Future<void> _save() async {
    final product = _selectedProduct;
    if (product == null) {
      CustomSnackbar.showError(context, 'Please select a product');
      return;
    }
    final qty = _qty;
    if (qty <= 0) {
      CustomSnackbar.showError(context, 'Quantity must be greater than 0');
      return;
    }

    setState(() => _saving = true);

    final id = await widget.service.addLine(
      taskId: widget.taskId,
      productId: product.id,
      qty: qty,
      priceUnit: _price,
    );
    final ok = id != null;

    if (!mounted) return;
    setState(() => _saving = false);

    if (ok) {
      Navigator.pop(context, true);
    } else {
      CustomSnackbar.showError(context, 'Failed to save product');
    }
  }

  /// Builds an upper-case field label, with a red asterisk when [required].
  Widget _label(String text, bool isDark, {bool required = false}) {
    return Text.rich(
      TextSpan(
        text: text.toUpperCase(),
        style: GoogleFonts.manrope(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: isDark ? Colors.white60 : const Color(0xFF6B7280),
        ),
        children: [
          if (required)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: AppColors.error),
            ),
        ],
      ),
    );
  }

  /// Formats [v] with two decimals prefixed by the currency symbol.
  String _money(double v) => '$_currency${v.toStringAsFixed(2)}';

  /// Builds an outlined quick-quantity button labelled [label] that runs [onTap].
  Widget _quickChip(String label, VoidCallback onTap, bool isDark) {
    return Expanded(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: isDark ? Colors.white70 : const Color(0xFF374151),
          side: BorderSide(color: isDark ? Colors.white24 : Colors.black26),
          minimumSize: const Size.fromHeight(40),
          padding: EdgeInsets.zero,
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(label),
      ),
    );
  }

  /// Builds the card showing the unit price of [p] and the total for [qty].
  /// The unit price is shown as zero when the visit is under warranty.
  Widget _priceCard(ProductSuggestion p, double qty, bool isDark) {
    final muted = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final unit = widget.underWarranty ? 0.0 : p.listPrice;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? Colors.white10 : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.underWarranty ? 'Unit Price (under warranty)' : 'Unit Price',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                const SizedBox(height: 2),
                Text(
                  _money(unit),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('Total', style: TextStyle(fontSize: 12, color: muted)),
              const SizedBox(height: 2),
              Text(
                _money(unit * qty),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: primaryColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Minus / plus inside the quantity field (prefix / suffix position).
  Widget _stepIcon(
    List<List<dynamic>> icon,
    VoidCallback? onTap,
    bool isDark,
  ) {
    final color = onTap != null
        ? primaryColor
        : (isDark ? Colors.white24 : Colors.black26);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        width: 52,
        height: 52,
        child: Center(child: HugeIcon(icon: icon, color: color, size: 22)),
      ),
    );
  }

  /// 48px outlined icon button (scan, minus, plus). Disabled = muted grey.
  Widget _squareButton({
    List<List<dynamic>>? icon,
    IconData? iconData,
    required VoidCallback? onTap,
    required bool isDark,
    bool busy = false,
  }) {
    final enabled = onTap != null || busy;
    final color = enabled
        ? primaryColor
        : (isDark ? Colors.white24 : Colors.black26);
    final border = enabled
        ? primaryColor
        : (isDark ? Colors.white12 : Colors.black12);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border, width: 1.4),
          ),
          child: Center(
            child: busy
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: MoboLoader(color: primaryColor),
                  )
                : (iconData != null
                    ? Icon(iconData, color: color, size: 26)
                    : HugeIcon(icon: icon!, color: color, size: 22)),
          ),
        ),
      ),
    );
  }

  @override
  /// Builds the sheet: product picker with scan button, quantity stepper, quick chips,
  /// price card and the Add Product button.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final textColor = isDark ? Colors.white : Colors.black87;
    final media = MediaQuery.of(context);
    final maxBody = media.size.height *
        (media.orientation == Orientation.landscape ? 0.5 : 0.62);
    final product = _selectedProduct;
    final qty = _qty;

    return TaskFormSheetShell(
      isDark: isDark,
      title: 'Add Product',
      handleLightColor: Colors.black12,
      spacingAfterTitleRow: 14,
      topPadding: 14,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxBody),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.only(top: 4, bottom: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Product', isDark, required: true),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ProductTypeaheadField(
                          service: widget.service,
                          selectedProduct: product,
                          imageUrlBuilder: _productImageUrl,
                          imageHeaders: _imageHeaders,
                          isDark: isDark,
                          hintText: 'Search product',
                          outlined: true,
                          onChanged: (p) {
                            setState(() {
                              _selectedProduct = p;
                              _price = p?.listPrice ?? 0.0;
                              _scanMessage = null;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      _squareButton(
                        iconData: Icons.qr_code_scanner_rounded,
                        onTap: _scanning ? null : _scan,
                        isDark: isDark,
                        busy: _scanning,
                      ),
                    ],
                  ),
                  if (_scanMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const HugeIcon(
                            icon: HugeIcons.strokeRoundedAlert02,
                            color: AppColors.error,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _scanMessage!,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.error,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      _label('Quantity', isDark),
                      const Spacer(),
                      if (product != null && product.uomName.isNotEmpty)
                        Text.rich(
                          TextSpan(
                            text: 'Unit: ',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white54
                                  : const Color(0xFF6B7280),
                            ),
                            children: [
                              TextSpan(
                                text: product.uomName,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: textColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? Colors.white24 : Colors.black26,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      children: [
                        _stepIcon(
                          HugeIcons.strokeRoundedMinusSign,
                          qty > 1 ? () => _stepQty(-1) : null,
                          isDark,
                        ),
                        Expanded(
                          child: Theme(
                            // Strip the app-wide input theme (fill + borders)
                            // so only the outer outline shows.
                            data: Theme.of(context).copyWith(
                              inputDecorationTheme: const InputDecorationTheme(
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            child: TextField(
                              controller: _qtyCtrl,
                              textAlign: TextAlign.center,
                              cursorColor: primaryColor,
                              onChanged: (_) => setState(() {}),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[\d.]'),
                                ),
                              ],
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: textColor,
                              ),
                              decoration: InputDecoration(
                                isCollapsed: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                                hintText: '1',
                                hintStyle: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38,
                                ),
                              ),
                            ),
                          ),
                        ),
                        _stepIcon(
                          HugeIcons.strokeRoundedAdd01,
                          () => _stepQty(1),
                          isDark,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _quickChip(
                        '1 ${product != null && product.uomName.isNotEmpty ? product.uomName.toLowerCase() : 'pc'}',
                        () => setState(() => _qtyCtrl.text = '1'),
                        isDark,
                      ),
                      const SizedBox(width: 8),
                      _quickChip('+2', () => _stepQty(2), isDark),
                      const SizedBox(width: 8),
                      _quickChip('+5', () => _stepQty(5), isDark),
                      const SizedBox(width: 8),
                      _quickChip('+10', () => _stepQty(10), isDark),
                    ],
                  ),
                  if (product != null) ...[
                    const SizedBox(height: 18),
                    _priceCard(product, qty, isDark),
                  ],
                ],
              ),
            ),
          ),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed:
                  (_saving || product == null || qty <= 0) ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: MoboLoader(color: Colors.white),
                    )
                  : const HugeIcon(
                      icon: HugeIcons.strokeRoundedAdd01,
                      color: Colors.white,
                      size: 20,
                    ),
              label: Text(_saving ? 'Adding...' : 'Add Product'),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppColors.buttonDisabledBg(isDark),
                disabledForegroundColor: AppColors.buttonDisabledFg,
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Travel fee sheet ───────────────────────────────────────────────────────────

/// Bottom sheet to add the configured travel-fee product to a visit.
/// Asks for a distance when the fee is charged per kilometre, otherwise adds a fixed fee.
class _TravelFeeSheet extends StatefulWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Service used to create the travel-fee line.
  final TaskProductService service;
  /// Id of the planning shift (visit) the fee is added to.
  final int slotId;
  /// Travel-fee product, price and pricing mode.
  final TravelFeeConfig config;
  /// Currency symbol prefixed to money amounts.
  final String currency;

  const _TravelFeeSheet({
    required this.isDark,
    required this.service,
    required this.slotId,
    required this.config,
    required this.currency,
  });

  @override
  State<_TravelFeeSheet> createState() => _TravelFeeSheetState();
}

/// State for [_TravelFeeSheet]: the distance field and saving flag.
class _TravelFeeSheetState extends State<_TravelFeeSheet> {
  /// Controller for the distance (km) field.
  final _qtyCtrl = TextEditingController(text: '1');
  /// True while the fee is being added.
  bool _saving = false;

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  /// Quantity to charge: the typed distance for per-distance fees, always 1 for a fixed fee.
  double get _qty => widget.config.perDistance
      ? (double.tryParse(_qtyCtrl.text.trim()) ?? 0)
      : 1;

  /// Formats [v] with two decimals prefixed by the currency symbol.
  String _money(double v) => '${widget.currency}${v.toStringAsFixed(2)}';

  /// Adds the travel fee to the visit and closes the sheet with `true`, or shows the error.
  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await widget.service.addTravelFee(
      slotId: widget.slotId,
      config: widget.config,
      qty: _qty,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      CustomSnackbar.showError(context, error);
    }
  }

  @override
  /// Builds the sheet: fee summary, optional distance field, animated total and the add button.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final cfg = widget.config;
    final muted = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final fg = isDark ? Colors.white : Colors.black87;

    return TaskFormSheetShell(
      isDark: isDark,
      title: 'Add Travel Fee',
      subtitle: cfg.perDistance ? 'Charged per distance' : 'Fixed fee',
      handleLightColor: Colors.black12,
      spacingAfterTitleRow: 18,
      topPadding: 14,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? Colors.white10 : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white12 : const Color(0xFFE5E7EB),
              ),
            ),
            child: Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCar01,
                  color: primaryColor,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cfg.name,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_money(cfg.unitPrice)}${cfg.perDistance ? ' per km' : ''}',
                        style: TextStyle(fontSize: 12.5, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (cfg.perDistance) ...[
            const SizedBox(height: 18),
            Text(
              'DISTANCE (KM)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: muted,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? Colors.white24 : Colors.black26,
                  width: 1.2,
                ),
              ),
              alignment: Alignment.center,
              child: Theme(
                data: Theme.of(context).copyWith(
                  inputDecorationTheme: const InputDecorationTheme(
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                child: TextField(
                  controller: _qtyCtrl,
                  cursorColor: primaryColor,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                  ],
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                  decoration: const InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: '0',
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Text('Total', style: TextStyle(fontSize: 14, color: muted)),
              const Spacer(),
              // The total eases to its new value as the distance changes.
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: cfg.unitPrice * _qty),
                duration: Motion.standard,
                curve: Motion.enter,
                builder: (_, v, _) => Text(
                  _money(v),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: primaryColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: (_saving || _qty <= 0) ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: MoboLoader(color: Colors.white),
                    )
                  : const HugeIcon(
                      icon: HugeIcons.strokeRoundedAdd01,
                      color: Colors.white,
                      size: 20,
                    ),
              label: Text(_saving ? 'Adding...' : 'Add Travel Fee'),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppColors.buttonDisabledBg(isDark),
                disabledForegroundColor: AppColors.buttonDisabledFg,
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shimmer ────────────────────────────────────────────────────────────────────

/// Skeleton shown while the products tab loads, mimicking the table.
class _ProductsShimmer extends StatelessWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  const _ProductsShimmer({required this.isDark});

  @override
  /// Builds the placeholder header and rows inside a [Shimmer].
  Widget build(BuildContext context) {
    final base = isDark ? AppColors.shimmerBaseDark : const Color(0xFFE8E8EC);
    final highlight = isDark ? AppColors.shimmerHighDark : AppColors.inputFillLight;
    final divColor = isDark ? AppColors.elevatedDark : AppColors.dividerLight;

    return Shimmer.fromColors(
      baseColor: base,
      highlightColor: highlight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                ShimmerBone(width: 70, height: 14, base: base),
                const Spacer(),
                ShimmerBone(width: 70, height: 32, base: base, radius: 10),
              ],
            ),
          ),
          // Table header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              decoration: BoxDecoration(
                color: base,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(flex: 4, child: ShimmerBone(width: 60, height: 12, base: base)),
                  Expanded(flex: 2, child: ShimmerBone(width: 30, height: 12, base: base)),
                  Expanded(flex: 3, child: ShimmerBone(width: 40, height: 12, base: base)),
                  Expanded(flex: 3, child: ShimmerBone(width: 50, height: 12, base: base)),
                  const SizedBox(width: 52),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: divColor, indent: 16, endIndent: 16),
          for (int i = 0; i < 3; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ShimmerBone(width: 100, height: 13, base: base),
                          const SizedBox(height: 4),
                          ShimmerBone(width: 50, height: 10, base: base),
                        ],
                      ),
                    ),
                    Expanded(flex: 2, child: ShimmerBone(width: 24, height: 13, base: base)),
                    Expanded(flex: 3, child: ShimmerBone(width: 40, height: 13, base: base)),
                    Expanded(flex: 3, child: ShimmerBone(width: 48, height: 13, base: base)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ShimmerBone(width: 26, height: 26, base: base, radius: 7),
                        const SizedBox(width: 6),
                        ShimmerBone(width: 26, height: 26, base: base, radius: 7),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (i < 2) Divider(height: 1, color: divColor, indent: 16, endIndent: 16),
          ],
        ],
      ),
    );
  }
}
