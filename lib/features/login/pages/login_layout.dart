import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'dart:async';
import 'dart:math' as math;


/// Shared scaffold of the login flow screens.
///
/// Draws the branded background, the app logo and name, a centered title and
/// subtitle, and hosts the screen-specific [child] (usually a form) in a scrollable
/// area whose input fields use the login look (white fill, no border).
class LoginLayout extends StatelessWidget {
  /// Heading shown above the form.
  final String title;
  /// Smaller descriptive text shown under the [title].
  final String subtitle;
  /// Screen-specific content, normally a [Form].
  final Widget child;
  /// Optional back button; it is expected to be a [Positioned] widget placed over the stack.
  final Widget? backButton;

  const LoginLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.backButton,
  });

  /// Builds the background, header, scrollable form area and optional back button.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Let Flutter handle system UI automatically

    return Scaffold(
      body: Stack(children: [
        // Background
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[950] : Colors.grey[50],
              image: DecorationImage(
                //set your login image
                image: AssetImage('assets/images/loginbg.png'),
                fit: BoxFit.cover,
                colorFilter: ColorFilter.mode(
                  isDark
                      ? Colors.black.withOpacity(1)
                      : Colors.white.withOpacity(1),
                  BlendMode.dstATop,
                ),
              ),
            ),
          ),
        ),

        // Main content
        LayoutBuilder(
          builder: (context, viewportConstraints) {
            return Column(
              children: [
                // App name and logo at the top
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 68),
                    child: _buildAppHeader(),
                  ),
                ),

                // Scrollable content area for sign-in form
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: viewportConstraints.maxHeight - 180, /// Account for header height
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 400),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24.0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Sign In header
                                _buildSignInHeader(),
                                const SizedBox(height: 40),

                                // Form section with consistent theme
                                Theme(
                                  data: Theme.of(context).copyWith(
                                    inputDecorationTheme: Theme.of(context)
                                        .inputDecorationTheme
                                        .copyWith(
                                      errorStyle: const TextStyle(
                                        color: Colors.white,
                                      ),
                                      errorBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(
                                          color: Colors.red[900]!,
                                          width: 1.0,
                                        ),
                                      ),
                                      focusedErrorBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(
                                          color: Colors.white,
                                          width: 1.5,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide.none,
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                  child: child,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),

        // Back button (if provided)
        if (backButton != null) backButton!,
      ]),
    );
  }

  /// Build app header (Sales App + logo at top)
  Widget _buildAppHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // The PNG carries ~16 percent transparent padding on every side;
          // Align's width/heightFactor crops it off so the gap to the name is real.
          ClipRect(
            child: Align(
              widthFactor: 0.69,
              heightFactor: 0.69,
              child: Image.asset(
                "assets/logo_white_transparent.png",
                // ~35px of visible gear: about the height of the 28px name
                // beside it, so the two read as one lockup.
                width: 50,
                height: 50,
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(width: 10),
          // `Flexible` + `FittedBox` lets the name shrink to fit on
          // narrow screens instead of overflowing past the edge of the
          // screen at its full fontSize: 28.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'mobo field service',
                maxLines: 1,
                style: const TextStyle(
                  fontFamily: 'MyFont',
                  color: Colors.white,
                  fontSize: 28,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Build sign in header (centered)
  Widget _buildSignInHeader() {
    return Column(
      children: [
        // "Sign In" text
        Text(
          title,
          style: GoogleFonts.montserrat(
            fontWeight: FontWeight.w600,
            color: Colors.white,
            fontSize: 22,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),

        // Subtitle text
        Text(
          subtitle,
          style: GoogleFonts.manrope(
            color: Colors.white70,
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// Common text field builder for login screens
class LoginTextField extends StatelessWidget {
  /// Controller holding the field text.
  final TextEditingController controller;
  /// Placeholder text shown while the field is empty.
  final String hint;
  /// Icon shown at the start of the field.
  final Widget prefixIcon;
  final TextInputType? keyboardType;
  /// Whether the text is hidden (password fields).
  final bool obscureText;
  final bool enabled;
  final String? Function(String?)? validator;
  final Widget? suffixIcon;
  /// When true, an error icon replaces the suffix icon.
  final bool hasError;
  final ValueChanged<String>? onChanged;
  final AutovalidateMode? autovalidateMode;
  final FocusNode? focusNode;
  final bool autofocus;
  /// Keyboard action button (e.g. next / done).
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;
  /// Autofill hints for password managers (username, password...).
  final List<String>? autofillHints;
  /// Optional override of the validation message style.
  final TextStyle? errorStyle;
  /// Optional border used when the field is invalid.
  final InputBorder? errorBorder;
  /// Optional border used when the field is invalid and focused.
  final InputBorder? focusedErrorBorder;

  const LoginTextField({
    super.key,
    required this.controller,
    required this.hint,
    required this.prefixIcon,
    this.keyboardType,
    this.obscureText = false,
    this.enabled = true,
    this.validator,
    this.suffixIcon,
    this.hasError = false,
    this.onChanged,
    this.autovalidateMode,
    this.focusNode,
    this.autofocus = false,
    this.textInputAction,
    this.onFieldSubmitted,
    this.autofillHints,
    this.errorStyle,
    this.errorBorder,
    this.focusedErrorBorder,
  });

  /// Builds the white, borderless [TextFormField] used across the login screens.
  @override
  Widget build(BuildContext context) {
    return TextFormField(
      autofillHints: autofillHints,
      cursorColor: Colors.black,
      style: GoogleFonts.manrope(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Colors.black,
      ),
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      keyboardType: keyboardType,
      obscureText: obscureText,
      textInputAction: textInputAction,
      onFieldSubmitted: onFieldSubmitted,
      enabled: enabled,
      validator: validator,
      autovalidateMode: autovalidateMode,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.manrope(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: Colors.black.withOpacity(.4)),
        prefixIcon:Padding(
          padding: const EdgeInsets.all(15),
          child: prefixIcon,
        ),
        prefixIconColor: WidgetStateColor.resolveWith(
              (states) => states.contains(WidgetState.disabled)
              ? Colors.black26
              : Colors.black54,
        ),
        suffixIcon: hasError
            ? Icon(
          Icons.error_outline,
          color: Colors.red,
          size: 20,
        )
            : suffixIcon,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding:
        const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        errorStyle: errorStyle,
        errorBorder: errorBorder,
        focusedErrorBorder: focusedErrorBorder,
      ),
    );
  }
}

/// Common dropdown field builder for login screens
class LoginDropdownField extends StatefulWidget {
  /// Text shown when no database is selected.
  final String hint;
  /// Currently selected item; ignored if it is not part of [items].
  final String? value;
  /// Selectable items; duplicates are removed before display.
  final List<String> items;
  /// Called with the chosen item; a null callback disables the field.
  final void Function(String?)? onChanged;
  final String? Function(String?)? validator;
  /// When true and nothing is selected, an error icon is shown.
  final bool hasError;
  final AutovalidateMode? autovalidateMode;

  const LoginDropdownField({
    super.key,
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
    required this.validator,
    this.hasError = false,
    this.autovalidateMode,
  });

  @override
  State<LoginDropdownField> createState() => _LoginDropdownFieldState();
}

/// State for [LoginDropdownField]; manages the overlay list that implements the dropdown menu.
class _LoginDropdownFieldState extends State<LoginDropdownField> {
  /// Anchors the overlay menu to the field.
  final LayerLink _layerLink = LayerLink();
  /// The open dropdown menu, or null when it is closed.
  OverlayEntry? _overlayEntry;

  @override
  void dispose() {
    _removeOverlay();
    super.dispose();
  }

  /// Dismisses the keyboard, waits for it to close and then opens the dropdown menu.
  Future<void> _handleMenuOpen(BuildContext context) async {
    // Close keyboard immediately
    FocusScope.of(context).unfocus();

    // Wait for keyboard to close, then open dropdown
    await Future.delayed(const Duration(milliseconds: 250));

    if (!mounted) return;
    _showDropdownOverlay();
  }

  /// Opens the dropdown as an overlay below the field.
  ///
  /// The list is limited to five visible rows and to the space left under the
  /// field; tapping outside closes it. Does nothing when there are no items or the
  /// menu is already open.
  void _showDropdownOverlay() {
    final uniqueItems = widget.items.toSet().toList();
    if (uniqueItems.isEmpty) return;
    if (_overlayEntry != null) return; /// already open

    // Calculate field width
    final renderBox = context.findRenderObject() as RenderBox?;
    final fieldWidth = renderBox?.size.width ?? (MediaQuery.of(context).size.width - 48);
    // Calculate dynamic height so the dropdown doesn't hit the bottom of the screen
    final fieldOffset = renderBox?.localToGlobal(Offset.zero) ?? Offset.zero;
    final screenHeight = MediaQuery.of(context).size.height;
    final fieldHeight = renderBox?.size.height ?? 0;
    final availableBelow = screenHeight - (fieldOffset.dy + fieldHeight) - 16; // keep 16px margin
    // Limit visible items to 5 rows (others scroll)
    const double itemHeight = 44.0; // consistent row height
    const double listVerticalPadding = 16.0; // 8 top + 8 bottom
    final double heightForFiveItems = itemHeight * 5 + listVerticalPadding;
    final double maxDropdownHeight = math.max(
      120.0, /// minimum sensible height (~2 items)
      math.min(availableBelow, heightForFiveItems),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;

    _overlayEntry = OverlayEntry(
      builder: (overlayContext) => Stack(
        children: [
          // Tap outside to dismiss
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _hideDropdown,
            ),
          ),
          Positioned(
            width: fieldWidth,
            child: CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              offset: const Offset(0, 58),
              child: Material(
                elevation: 12.0,
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                shadowColor: Colors.black.withOpacity(0.2),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withOpacity(0.1)
                          : Colors.black.withOpacity(0.1),
                      width: 1,
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxDropdownHeight),
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shrinkWrap: true,
                      itemExtent: itemHeight,
                      itemCount: uniqueItems.length,
                      itemBuilder: (context, index) {
                        final item = uniqueItems[index];
                        return InkWell(
                          onTap: () {
                            widget.onChanged?.call(item);
                            _hideDropdown();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            child: Text(
                              item,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.manrope(
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    // Insert into overlay layer after build frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayEntry == null) return;
      final overlayState = Overlay.maybeOf(context);
      if (overlayState != null && overlayState.mounted) {
        overlayState.insert(_overlayEntry!);
      }
    });
  }

  /// Closes the dropdown menu.
  void _hideDropdown() {
    _removeOverlay();
  }

  /// Removes the overlay entry, if any.
  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  /// Builds a form field that mirrors the externally supplied value and opens the overlay menu on tap.
  @override
  Widget build(BuildContext context) {
    final uniqueItems = widget.items.toSet().toList();
    final safeValue = uniqueItems.contains(widget.value) ? widget.value : null;
    final bool isEnabled = widget.onChanged != null;

    return CompositedTransformTarget(
      link: _layerLink,
      child: FormField<String>(
      initialValue: safeValue,
      validator: widget.validator,
      autovalidateMode: widget.autovalidateMode,
      builder: (field) {
        // Keep the FormField's internal value in sync with the external widget.value
        final externalValue = uniqueItems.contains(widget.value) ? widget.value : null;
        if (field.value != externalValue) {
          // Schedule the change after build to avoid setState during build
          WidgetsBinding.instance.addPostFrameCallback((_) {
            field.didChange(externalValue);
          });
        }

        // Always use the external (provider-backed) value for display
        final effectiveValue = externalValue;
        final showErrorIcon =
            widget.hasError && (effectiveValue == null || effectiveValue.isEmpty);

        return Builder(
          builder: (rowCtx) {
            return InkWell(
              onTap: () => _handleMenuOpen(rowCtx),
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                isEmpty: (effectiveValue == null || effectiveValue.isEmpty),
                decoration: InputDecoration(
                  enabled: isEnabled,
                  prefixIcon: Icon(
                    Icons.storage,
                    size: 20,
                  ),
                  prefixIconColor: WidgetStateColor.resolveWith(
                        (states) => states.contains(WidgetState.disabled)
                        ? Colors.black26
                        : Colors.black54,
                  ),
                  suffixIcon: showErrorIcon
                      ? Icon(
                          Icons.error,
                          color: Colors.red[900],
                          size: 20,
                        )
                      : InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            if (_overlayEntry == null) {
                              _handleMenuOpen(rowCtx);
                            } else {
                              _hideDropdown();
                            }
                          },
                          child: Icon(
                            _overlayEntry == null
                                ? Icons.keyboard_arrow_down
                                : Icons.keyboard_arrow_up,
                            size: 20,
                            color: isEnabled ? Colors.black54 : Colors.black26,
                          ),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  errorText: field.errorText,
                  errorStyle: const TextStyle(color: Colors.white),
                ),
                child: Text(
                  effectiveValue ?? widget.hint,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.manrope(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: (effectiveValue == null || effectiveValue.isEmpty)
                        ? Colors.black.withOpacity(.4)
                        : Colors.black,
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
    );
  }
}

/// Common error display widget
class LoginErrorDisplay extends StatelessWidget {
  /// Message to show, or null to show nothing.
  final String? error;

  const LoginErrorDisplay({
    super.key,
    required this.error,
  });

  /// Builds the error row with a cross-fade; reserves a fixed height so the layout does not jump.
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: error != null
            ? Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(Icons.error,
                  color: Colors.white, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  error!,
                  style: const TextStyle(
                    fontFamily: 'Montserrat',
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// URL text field with integrated protocol dropdown
class LoginUrlTextField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  /// Icon shown at the start of the field, before the protocol selector.
  final IconData prefixIcon;
  final bool enabled;
  final String? Function(String?)? validator;
  final bool hasError;
  final ValueChanged<String>? onChanged;
  final AutovalidateMode? autovalidateMode;
  final FocusNode? focusNode;
  final bool autofocus;
  /// Protocol currently selected in the dropdown (`http://` or `https://`).
  final String selectedProtocol;
  /// Called when the protocol changes, either via the menu or because a typed URL contained one.
  final ValueChanged<String>? onProtocolChanged;
  /// Shows a small progress indicator in the field (e.g. while databases are fetched).
  final bool isLoading;
  /// Notifies parent when user typed/pasted a full URL with protocol (http/https)
  final VoidCallback? onProtocolAutoDetected;

  const LoginUrlTextField({
    super.key,
    required this.controller,
    required this.hint,
    required this.prefixIcon,
    this.enabled = true,
    this.validator,
    this.hasError = false,
    this.onChanged,
    this.autovalidateMode,
    this.focusNode,
    this.autofocus = false,
    this.selectedProtocol = 'https://',
    this.onProtocolChanged,
    this.isLoading = false,
    this.onProtocolAutoDetected,
  });

  @override
  State<LoginUrlTextField> createState() => _LoginUrlTextFieldState();
}

/// State for [LoginUrlTextField]; detects a protocol typed or pasted into the field and moves it to the selector.
class _LoginUrlTextFieldState extends State<LoginUrlTextField> {
  /// Re-entrancy guard set while the controller text is rewritten by [_handleTypedProtocolInField].
  bool _isAdjustingText = false;

  @override
  void initState() {
    super.initState();
    // Listen for user typing/pasting a full URL including protocol
    widget.controller.addListener(_handleTypedProtocolInField);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleTypedProtocolInField);
    super.dispose();
  }

  /// Detects a leading `http://` or `https://` in the text.
  ///
  /// When found, notifies the parent, updates the protocol selector and strips the
  /// protocol from the field so only the host remains.
  void _handleTypedProtocolInField() {
    if (_isAdjustingText) return;
    final raw = widget.controller.text;
    final text = raw.trim();
    if (text.isEmpty) return;

    String? detectedProtocol;
    String domain = text;

    if (text.startsWith('http://')) {
      detectedProtocol = 'http://';
      domain = text.substring(7);
    } else if (text.startsWith('https://')) {
      detectedProtocol = 'https://';
      domain = text.substring(8);
    }

    if (detectedProtocol != null) {
      // Inform parent that a full URL with protocol was entered
      widget.onProtocolAutoDetected?.call();
      _isAdjustingText = true;
      try {
        // Update protocol selector if different
        if (widget.onProtocolChanged != null &&
            widget.selectedProtocol != detectedProtocol) {
          widget.onProtocolChanged!(detectedProtocol);
        }

        // Strip protocol from the text field so only domain/host remains
        if (domain != raw) {
          widget.controller
            ..text = domain
            ..selection = TextSelection.collapsed(offset: domain.length);
          // Propagate sanitized value to parent listeners
          widget.onChanged?.call(domain);
        }
      } finally {
        _isAdjustingText = false;
      }
    }
  }

  /// Dismisses the keyboard, waits for it to close and then opens the protocol menu.
  Future<void> _handleProtocolMenuOpen(BuildContext context) async {
    // Close keyboard immediately
    FocusScope.of(context).unfocus();

    // Wait for keyboard to close, then open dropdown
    await Future.delayed(const Duration(milliseconds: 250));

    if (!mounted) return;
    _openProtocolMenu(context);
  }

  /// Shows the `http://` / `https://` popup menu below the field and reports the selection.
  Future<void> _openProtocolMenu(BuildContext context) async {
    final RenderBox? button = context.findRenderObject() as RenderBox?;
    if (button == null) return;

    final RenderBox overlay = Navigator.of(context)
        .overlay!
        .context
        .findRenderObject() as RenderBox;
    final Offset offset = button.localToGlobal(Offset.zero, ancestor: overlay);
    final Size size = button.size;

    final selected = await showMenu<String>(
      context: context,
      color: Colors.white,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(
            offset.dx, offset.dy + size.height, size.width, 0),
        Offset.zero & overlay.size,
      ),
      constraints: BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
      ),
      items: ['http://', 'https://']
          .map((p) => PopupMenuItem<String>(
        value: p,
        child: Text(
          p,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.manrope(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Colors.black,
          ),
        ),
      ))
          .toList(),
    );

    if (selected != null && mounted) {
      widget.onProtocolChanged?.call(selected);
    }
  }

  /// Builds the URL field with a server icon, the protocol selector and a loading or error indicator.
  @override
  Widget build(BuildContext context) {
    return TextFormField(
      cursorColor: Colors.black,
      style: GoogleFonts.manrope(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: Colors.black,
      ),
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      validator: widget.validator,
      autovalidateMode: widget.autovalidateMode,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: GoogleFonts.manrope(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: Colors.black.withOpacity(.4)),
        prefixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Server icon
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 8),
              child: Icon(
                widget.prefixIcon,
                size: 20,
                color: widget.enabled ? Colors.black54 : Colors.black26,
              ),
            ),
            // Protocol dropdown
            Container(
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(
                    color: Colors.black.withOpacity(0.2),
                    width: 1,
                  ),
                ),
              ),
              child: Builder(
                builder: (ctx) {
                  return InkWell(
                    onTap: () => _handleProtocolMenuOpen(ctx),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.selectedProtocol,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: widget.enabled ? Colors.black : Colors.black26,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 16,
                            color: widget.enabled ? Colors.black54 : Colors.black26,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 0,
          minHeight: 0,
        ),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isLoading)
              Padding(
                padding: const EdgeInsets.only(right: 20),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.black54),
                  ),
                ),
              )
            else if (widget.hasError && !widget.isLoading)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  Icons.error_outline,
                  color: Colors.red,
                  size: 20,
                ),
              ),
          ],
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.only(
          left: 0,
          right: 20,
          top: 16,
          bottom: 16,
        ),
      ),
    );
  }
}

/// Black, full-width action button of the login screens.
///
/// Disabled while [isLoading]; shows [loadingWidget] instead of the label then.
class LoginButton extends StatelessWidget {
  /// Button label.
  final String text;
  /// Tap callback; null disables the button.
  final VoidCallback? onPressed;
  /// Whether an operation is in progress; disables the button.
  final bool isLoading;
  /// Content shown instead of the label while [isLoading] is true.
  final Widget? loadingWidget;
  /// Overrides the theme's disabled background colour.
  final Color? disabledBackgroundColor;
  /// Overrides the theme's disabled text colour.
  final Color? disabledForegroundColor;

  const LoginButton({
    super.key,
    required this.text,
    this.onPressed,
    this.isLoading = false,
    this.loadingWidget,
    this.disabledBackgroundColor,
    this.disabledForegroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 48,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          disabledBackgroundColor:
              disabledBackgroundColor ?? AppColors.buttonDisabledBg(isDark),
          disabledForegroundColor:
              disabledForegroundColor ?? AppColors.buttonDisabledFg,
          overlayColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: isLoading && loadingWidget != null
            ? loadingWidget!
            : Text(
          text,
          style: GoogleFonts.manrope(
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}