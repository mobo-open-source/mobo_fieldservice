import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:provider/provider.dart';
import '../../../shared/widgets/toggles/mobo_checkbox.dart';
import '../../../core/const/app_colors.dart';
import '../../../core/services/session_service.dart';
import '../providers/company_provider.dart';

/// A comprehensive company selector widget with two modes:
/// 1. Compact mode: Dropdown showing active company (for AppBar)
/// 2. Expanded mode: Bottom sheet with multi-select for allowed companies
class CompanySelectorWidget extends StatefulWidget {
  /// Whether multi-company selection is requested. Currently not consulted: the opened selector always supports multi-select.
  final bool showMultiSelect;
  /// Called after the user confirms a change to the active or allowed companies, so the host screen can reload its data.
  final VoidCallback? onCompanyChanged;

  const CompanySelectorWidget({
    super.key,
    this.showMultiSelect = false,
    this.onCompanyChanged,
  });

  @override
  State<CompanySelectorWidget> createState() => _CompanySelectorWidgetState();
}

/// State for [CompanySelectorWidget]; (re)loads the company list when the signed-in account changes or a load failed.
class _CompanySelectorWidgetState extends State<CompanySelectorWidget> {
  /// Tracks which session (userId@serverUrl) we last initialised for.
  /// Null = not yet initialised. On account switch the tuple changes, so the
  /// widget detects it and re-runs `CompanyProvider.initialize()` against the
  /// new session instead of rendering the previous account's company name.
  String? _initialisedFor;

  /// Guards the *automatic* retry-on-error path so a persistent failure (e.g.
  /// the server staying unreachable) retries exactly once instead of looping
  /// forever: initialize() fails -> notifyListeners() -> rebuild -> error is
  /// still non-null -> without this flag we'd schedule another initialize()
  /// immediately, fail again, and repeat indefinitely (looks like it's stuck
  /// "Loading..." because it never actually stops retrying).
  bool _hasAutoRetriedThisFailure = false;

  /// Builds an identity key (`user@server#database`) for the current session, or null when signed out.
  String? _sessionKey(SessionService session) {
    final s = session.currentSession;
    if (s == null) return null;
    return '${s.userId}@${s.serverUrl}#${s.database}';
  }

  /// Shows a loading pill, a tap-to-retry "No companies" pill, or the active company pill depending on the provider state.
  ///
  /// Also triggers [CompanyProvider.initialize] after the frame when a new account
  /// is detected or the previous attempt failed (retried only once per failure).
  @override
  Widget build(BuildContext context) {
    return Consumer2<CompanyProvider, SessionService>(
      builder: (context, provider, session, _) {
        final sessionKey = _sessionKey(session);

        // Re-run initialize when: first mount with no data, the logged-in user
        // changed (account switch), or the previous attempt failed (e.g. the
        // server was unreachable) — otherwise a single failed load would leave
        // the pill permanently stuck on "No companies" for the rest of the
        // session. Skip while already loading, skip once companies are
        // successfully loaded (avoid refetching on every tab switch), and
        // only auto-retry a given failure once to avoid retry-fail-retry
        // looping (the dashboard's own Retry action also re-triggers this
        // provider directly, so there's still a way to recover manually).
        final isNewSession =
            sessionKey != null && sessionKey != _initialisedFor;
        if (isNewSession) {
          _initialisedFor = sessionKey;
          _hasAutoRetriedThisFailure = false;
        }
        final shouldAutoRetry =
            provider.companies.isEmpty &&
            !provider.isLoading &&
            (isNewSession ||
                (provider.error != null && !_hasAutoRetriedThisFailure));
        if (shouldAutoRetry) {
          _hasAutoRetriedThisFailure = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) provider.initialize();
          });
        }

        if (provider.isLoading && provider.companies.isEmpty) {
          return _buildLoadingState(context);
        }

        if (provider.companies.isEmpty) {
          return _buildEmptyState(context);
        }

        return _buildCompactDropdown(context, provider);
      },
    );
  }

  /// Builds the pill shown while the first company load is in progress.
  Widget _buildLoadingState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: MoboLoader(color: isDark ? Colors.white70 : Colors.black54),
          ),
          const SizedBox(width: 8),
          Text(
            'Loading...',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the "No companies" pill; tapping it retries loading the list.
  Widget _buildEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Tap to try loading the companies again.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.read<CompanyProvider>().retry(),
      child: _emptyPill(isDark),
    );
  }

  /// Builds the visual "No companies" pill.
  Widget _emptyPill(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.white,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.apartment_rounded,
            size: 14,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
          const SizedBox(width: 8),
          Text(
            'No companies',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the app bar pill showing the active company (with a spinner while loading or switching); tapping it opens the selector.
  Widget _buildCompactDropdown(BuildContext context, CompanyProvider provider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white70 : Colors.black87;
    final rawName =
        provider.selectedCompany?['name']?.toString() ?? 'Select Company';
    final displayName = formatCompanyName(rawName);

    return InkWell(
      onTap: () => _showDropdownMenu(context, provider),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.apartment_rounded, size: 16, color: textColor),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                displayName,
                style: TextStyle(
                  fontSize: 13,
                  color: textColor,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
            const SizedBox(width: 4),
            if (provider.isLoading || provider.isSwitching) ...[
              SizedBox(
                width: 14,
                height: 14,
                child: MoboLoader(color: isDark ? Colors.white60 : Colors.black45),
              ),
              const SizedBox(width: 4),
            ],
            Icon(Icons.keyboard_arrow_down_rounded, color: textColor, size: 18),
          ],
        ),
      ),
    );
  }

  /// Opens the company selector and refreshes the company list in the background.
  ///
  /// Shown as a bottom sheet on screens narrower than 1000 logical pixels, otherwise
  /// as a popover anchored under the pill and clamped inside the viewport.
  void _showDropdownMenu(BuildContext context, CompanyProvider provider) async {
    // Always refetch on open to ensure we display up-to-date companies
    // Fire-and-forget so the UI opens immediately but shows a spinner while loading
    // ignore: unawaited_futures
    provider.initialize();
    final screenSize = MediaQuery.of(context).size;
    // Use bottom sheet on very narrow screens
    if (screenSize.width < 1000) {
      await showModalBottomSheet(
        context: context,
      useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Container(
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[900] : Colors.white,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
            ),
            padding: EdgeInsets.only(
              bottom: 16 + MediaQuery.of(context).padding.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Drag handle (§19), as on mobo_CRM's sheet.
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 12, bottom: 4),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.grey[700] : Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                _CompanyDropdownContent(
                  provider: provider,
                  onCompanyChanged: widget.onCompanyChanged,
                  width: screenSize.width, // take full width inside sheet
                ),
              ],
            ),
          );
        },
      );
      return;
    }

    // Popover for wider screens; clamp within viewport and set responsive width
    final RenderBox button = context.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;

    final buttonPosition = button.localToGlobal(Offset.zero, ancestor: overlay);
    final buttonSize = button.size;

    final double popoverWidth = math.min(360, screenSize.width - 24);
    final double left = math.max(
      12,
      math.min(buttonPosition.dx, screenSize.width - popoverWidth - 12),
    );
    final double top = math.min(
      buttonPosition.dy + buttonSize.height + 4,
      screenSize.height - 16 - 300, // leave room at bottom
    );

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              child: Material(
                elevation: 10,
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: popoverWidth),
                  child: _CompanyDropdownContent(
                    provider: provider,
                    onCompanyChanged: widget.onCompanyChanged,
                    width: popoverWidth,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }

  /// Returns the text inside the first pair of parentheses of [name], or [name] itself when there is none.
  ///
  /// Used to shorten names such as "Group (Branch)" in the pill.
  String formatCompanyName(String name) {
    final match = RegExp(r'\(([^)]+)\)').firstMatch(name);
    return match != null ? match.group(1)! : name;
  }
}

/// Content of the company selector sheet or popover: the list of companies with an active-company choice, allowed-company checkboxes and Reset/Confirm buttons.
class _CompanyDropdownContent extends StatefulWidget {
  /// Provider whose companies and selection are displayed and updated.
  final CompanyProvider provider;
  /// Called after a confirmed change.
  final VoidCallback? onCompanyChanged;
  /// Width of the content; defaults to 280 when null.
  final double? width;

  const _CompanyDropdownContent({
    required this.provider,
    this.onCompanyChanged,
    this.width,
  });

  @override
  State<_CompanyDropdownContent> createState() =>
      _CompanyDropdownContentState();
}

/// State for [_CompanyDropdownContent]; edits are held locally until the user confirms.
class _CompanyDropdownContentState extends State<_CompanyDropdownContent> {
  /// Company chosen as active in this sheet but not yet applied.
  late int _tempSelectedCompanyId;
  /// Companies ticked as allowed in this sheet but not yet applied.
  late Set<int> _tempAllowedCompanyIds;
  /// Whether the confirmed changes are currently being applied.
  bool _applying = false;

  /// Set once the user picks or ticks something, so a reload finishing
  /// underneath doesn't overwrite their choice (as in mobo_CRM).
  bool _edited = false;

  /// Copies the provider selection into the local edit state and listens for provider changes.
  @override
  void initState() {
    super.initState();
    _syncFromProvider();
    // Opening the selector reloads the companies; follow that reload instead
    // of showing the list (and selection) as it was when the sheet opened.
    widget.provider.addListener(_onProviderChanged);
  }

  @override
  void dispose() {
    widget.provider.removeListener(_onProviderChanged);
    super.dispose();
  }

  /// Resets the local edit state to the provider's current selection.
  void _syncFromProvider() {
    _tempSelectedCompanyId = widget.provider.selectedCompanyId ?? -1;
    _tempAllowedCompanyIds = widget.provider.selectedAllowedCompanyIds.toSet();
  }

  /// Follows provider updates (such as the reload started when the sheet opened) unless the user has already edited or changes are being applied.
  void _onProviderChanged() {
    if (!mounted) return;
    setState(() {
      if (!_edited && !_applying) _syncFromProvider();
    });
  }

  /// Applies the chosen active company and allowed companies through the provider, then closes the sheet.
  ///
  /// Just closes when nothing changed, and calls [_CompanyDropdownContent.onCompanyChanged]
  /// when something was applied.
  void _onConfirm() async {
    // If nothing changed, just close
    final noActiveChange =
        _tempSelectedCompanyId == widget.provider.selectedCompanyId;
    final noAllowedChange = _setEquals(
      _tempAllowedCompanyIds,
      widget.provider.selectedAllowedCompanyIds.toSet(),
    );
    if (noActiveChange && noAllowedChange) {
      if (mounted) Navigator.pop(context);
      return;
    }

    setState(() => _applying = true);
    bool changed = false;

    try {
      // 1. Switch active company if changed
      if (!noActiveChange) {
        await widget.provider.switchCompany(_tempSelectedCompanyId);
        changed = true;
      }

      if (!noAllowedChange) {
        await widget.provider.setAllowedCompanies(
          _tempAllowedCompanyIds.toList(),
        );
        changed = true;
      }

      if (changed) {
        widget.onCompanyChanged?.call();
      }
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        Navigator.pop(context);
      }
    }
  }

  /// Returns whether [a] and [b] contain the same ids.
  bool _setEquals(Set<int> a, Set<int> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  /// Builds the sheet content: an optional error banner, a loader or the company list, and the Reset/Confirm buttons.
  ///
  /// The active company's allowed checkbox is locked so it cannot be unticked, and
  /// Confirm is disabled until something differs from the provider's selection.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).primaryColor;
    final companies = widget.provider.companies;
    final waiting = companies.isEmpty && widget.provider.isLoading;

    return Container(
      width: widget.width ?? 280,
      constraints: const BoxConstraints(maxHeight: 480),
      decoration: BoxDecoration(
        color: isDark ? AppColors.popupDark : Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Error banner (if any)
          if (widget.provider.error != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.red.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.provider.error!,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          // Still loading and nothing to show yet.
          if (waiting)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: MoboLoader(color: primaryColor),
                ),
              ),
            )
          else
          // Company list
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: companies.length,
              itemBuilder: (context, index) {
                final company = companies[index];
                final companyId = company['id'] as int;
                final companyName = company['name']?.toString() ?? '-';

                final isActive = companyId == _tempSelectedCompanyId;
                final isAllowed = _tempAllowedCompanyIds.contains(companyId);

                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Material(
                    color: isActive
                        ? (isDark
                            ? Colors.white.withValues(alpha: 0.1)
                            : primaryColor.withValues(alpha: 0.1))
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _applying
                          ? null
                          : () {
                              setState(() {
                                _edited = true;
                                _tempSelectedCompanyId = companyId;
                                _tempAllowedCompanyIds.add(companyId);
                              });
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                companyName,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isActive
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: MoboCheckbox(
                                value: isAllowed,
                                onChanged: _applying
                                    ? null
                                    : (companyId == _tempSelectedCompanyId)
                                    ? null
                                    : (val) {
                                        setState(() {
                                          _edited = true;
                                          if (val == true) {
                                            _tempAllowedCompanyIds.add(
                                              companyId,
                                            );
                                          } else {
                                            _tempAllowedCompanyIds.remove(
                                              companyId,
                                            );
                                          }
                                        });
                                      },
                                size: 26,
                                // The active company's checkbox is locked
                                // (can't be unchecked) but should still
                                // read as checked, not greyed-out-disabled —
                                // same primary fill the enabled/checked
                                // state already uses (unaffected by theme,
                                // same as MoboCheckbox's own default).
                                disabledBorderColor: primaryColor,
                                disabledFillColor: primaryColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          // Action Buttons
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      // Like mobo_CRM: drop the choices made in this sheet
                      // and close -- nothing is applied.
                      onPressed: _applying
                          ? null
                          : () {
                              setState(_syncFromProvider);
                              Navigator.pop(context);
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryColor,
                        // Keep the same maroon look while the button is
                        // briefly disabled (resetting/applying) instead of
                        // falling back to the shared greyed-out look.
                        disabledForegroundColor: primaryColor,
                        minimumSize: const Size(double.infinity, 48),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: BorderSide(color: primaryColor, width: 1.5),
                      ),
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                          color: primaryColor,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final noActiveChange =
                          _tempSelectedCompanyId ==
                          widget.provider.selectedCompanyId;
                      final noAllowedChange = _setEquals(
                        _tempAllowedCompanyIds,
                        widget.provider.selectedAllowedCompanyIds.toSet(),
                      );
                      final disabled =
                          _applying ||
                          widget.provider.isSwitching ||
                          (noActiveChange && noAllowedChange);
                      return SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: disabled ? null : _onConfirm,
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 48),
                            // Mobo with white text in both themes (anything
                            // Mobo in light mode stays Mobo in dark).
                            backgroundColor: primaryColor,
                            foregroundColor: Colors.white,
                            // Keep the same look while disabled (no pending
                            // change yet) instead of the shared greyed-out
                            // disabled style — matches the reference design.
                            disabledBackgroundColor: primaryColor,
                            disabledForegroundColor: Colors.white,
                            elevation: 0,
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _applying
                              ? const ButtonLoading(
                                  label: 'Applying...',
                                  fontSize: 16,
                                )
                              : const Text(
                                  'Confirm',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 16,
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
