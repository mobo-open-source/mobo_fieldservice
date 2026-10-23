import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../../shared/widgets/sheets/task_form_sheet_shell.dart';
import 'package:shimmer/shimmer.dart';
import '../../../../core/const/app_colors.dart';
import '../../../../core/services/odoo_session_manager.dart';
import '../../model/task_model.dart';
import '../../model/task_product_model.dart';
import '../../services/task_product_service.dart';
import 'shimmer_bone.dart';
import '../../../../shared/widgets/scanner/barcode_scanner_screen.dart';
import 'task_section_widgets.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/product_typeahead_field.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';

class ProductsContent extends StatefulWidget {
  final TaskModel task;
  final bool isDark;

  const ProductsContent({
    super.key,
    required this.task,
    required this.isDark,
  });

  @override
  State<ProductsContent> createState() => _ProductsContentState();
}

class _ProductsContentState extends State<ProductsContent> {
  final _service = TaskProductService();
  List<TaskProductLine>? _lines;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final lines = await _service.fetchLines(widget.task.id);
      if (mounted) setState(() { _lines = lines; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Failed to load products'; _loading = false; });
    }
  }

  Future<void> _showAddSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProductBottomSheet(
        isDark: widget.isDark,
        service: _service,
        taskId: widget.task.id,
      ),
    );
    if (added == true) _load();
  }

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
      _load();
      CustomSnackbar.showSuccess(context, 'Product removed');
    } else {
      CustomSnackbar.showError(context, 'Failed to remove product');
    }
  }

  @override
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

    final lines = _lines ?? [];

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

        /// ── Empty state ─────────────────────────────────────────────
        if (lines.isEmpty)
          TaskEmptyCard(
            icon: HugeIcons.strokeRoundedPackage,
            title: 'No Products Added',
            subtitle: 'No products have been added to this task.',
            isDark: isDark,
          )
        else ...[
          /// ── Table ──────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: _ProductTable(
              lines: lines,
              isDark: isDark,
              onDelete: _deleteLine,
              onQtyChanged: (lineId, qty) => _service.updateLine(
                lineId: lineId,
                qty: qty,
                priceUnit: lines.firstWhere((l) => l.id == lineId).priceUnit,
              ),
            ),
          ),
          SizedBox(height: 20,)


        ],
      ],
    );
  }

}

/// ── Table ──────────────────────────────────────────────────────────────────────

class _ProductTable extends StatelessWidget {
  final List<TaskProductLine> lines;
  final bool isDark;
  final ValueChanged<TaskProductLine> onDelete;
  final Future<bool> Function(int lineId, double qty) onQtyChanged;

  const _ProductTable({
    required this.lines,
    required this.isDark,
    required this.onDelete,
    required this.onQtyChanged,
  });

  @override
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
            /// Header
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
                children: [
                  _ProductRow(
                    line: line,
                    isDark: isDark,
                    onDelete: () => onDelete(line),
                    onQtyChanged: (qty) => onQtyChanged(line.id, qty),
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

class _ProductRow extends StatefulWidget {
  final TaskProductLine line;
  final bool isDark;
  final VoidCallback onDelete;
  final Future<bool> Function(double qty) onQtyChanged;

  const _ProductRow({
    required this.line,
    required this.isDark,
    required this.onDelete,
    required this.onQtyChanged,
  });

  @override
  State<_ProductRow> createState() => _ProductRowState();
}

class _ProductRowState extends State<_ProductRow> {
  late double _qty;
  bool _updating = false;

  @override
  void initState() {
    super.initState();
    _qty = widget.line.qty;
  }

  Future<void> _changeQty(double delta) async {
    final newQty = _qty + delta;
    if (newQty < 1) return; /// minimum qty is 1
    setState(() { _qty = newQty; _updating = true; });
    final ok = await widget.onQtyChanged(newQty);
    if (mounted) setState(() => _updating = false);
    if (!ok && mounted) {
      setState(() => _qty = widget.line.qty); /// revert on failure
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final line = widget.line;
    final borderColor = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final subtotal = _qty * line.priceUnit;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          /// Product name + uom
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
                if (line.uomName.isNotEmpty)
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
            child: _updating
                ? const Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: primaryColor),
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
          /// Subtotal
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
          /// Delete
          GestureDetector(
            onTap: widget.onDelete,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.statusRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Icon(Icons.delete_outline_rounded, size: 14, color: AppColors.statusRed),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtNum(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
}

class _StepBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final bool isDark;
  final Color borderColor;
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

/// ── Add / Edit bottom sheet ────────────────────────────────────────────────────

class _ProductBottomSheet extends StatefulWidget {
  final bool isDark;
  final TaskProductService service;
  final int taskId;

  const _ProductBottomSheet({
    required this.isDark,
    required this.service,
    required this.taskId,
  });

  @override
  State<_ProductBottomSheet> createState() => _ProductBottomSheetState();
}

class _ProductBottomSheetState extends State<_ProductBottomSheet> {
  final _qtyCtrl = TextEditingController();

  ProductSuggestion? _selectedProduct;
  bool _saving = false;
  bool _scanning = false;
  String? _scanMessage; // shown when a scanned code finds nothing
  double _price = 0.0;
  String _serverUrl = '';
  String _sessionCookie = '';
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

  String _productImageUrl(int id) => '$_serverUrl/web/image/product.product/$id/image_128';
  Map<String, String> get _imageHeaders =>
      _sessionCookie.isNotEmpty ? {'Cookie': 'session_id=$_sessionCookie'} : {};

  double get _qty => double.tryParse(_qtyCtrl.text.trim()) ?? 0;

  String _fmtQty(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  void _stepQty(double delta) {
    final next = (_qty + delta).clamp(0, 99999).toDouble();
    setState(() => _qtyCtrl.text = _fmtQty(next));
  }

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

  String _money(double v) => '$_currency${v.toStringAsFixed(2)}';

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

  Widget _priceCard(ProductSuggestion p, double qty, bool isDark) {
    final muted = isDark ? Colors.white54 : const Color(0xFF6B7280);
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
                Text('Unit Price', style: TextStyle(fontSize: 12, color: muted)),
                const SizedBox(height: 2),
                Text(
                  _money(p.listPrice),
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
                _money(p.listPrice * qty),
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
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: primaryColor,
                    ),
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
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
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

/// ── Shimmer ────────────────────────────────────────────────────────────────────

class _ProductsShimmer extends StatelessWidget {
  final bool isDark;
  const _ProductsShimmer({required this.isDark});

  @override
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
