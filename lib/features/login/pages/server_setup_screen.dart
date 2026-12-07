import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../providers/login_provider.dart';
import 'credentials_screen.dart';
import '../../../core/routing/page_transition.dart';
import '../../../core/const/app_colors.dart';
import 'login_layout.dart';

/// First step of sign-in: the user enters the Odoo server address and picks a database.
///
/// The database list is fetched automatically (debounced) as the URL is typed or
/// selected. The Next button opens [CredentialsScreen] once a reachable server and
/// a database are chosen. Also used when adding another account.
class ServerSetupScreen extends StatefulWidget {
  /// Whether the flow adds an additional account rather than the first login; forwarded to [CredentialsScreen].
  final bool isAddingAccount;
  /// Shown inline (same as every other error on this screen) as soon as it
  /// first builds -- e.g. "this database has expired" after a forced logout
  /// landed here, which otherwise has no other way to explain itself.
  final String? initialErrorMessage;

  const ServerSetupScreen({
    super.key,
    this.isAddingAccount = false,
    this.initialErrorMessage,
  });

  @override
  State<ServerSetupScreen> createState() => _ServerSetupScreenState();
}

/// State for [ServerSetupScreen]; owns the [LoginProvider], validation flags and the URL debounce timer.
class _ServerSetupScreenState extends State<ServerSetupScreen>
    with TickerProviderStateMixin {
  /// Animation controllers
  late AnimationController _databaseFadeController;
  /// Fade / slide-in animation for the database dropdown.
  late Animation<double> _databaseFadeAnimation;

  /// Owned here (rather than via `ChangeNotifierProvider(create: ...)`) so
  /// `initialErrorMessage` can be seeded onto it before the first build --
  /// otherwise the very next sync-from-provider pass (see the Consumer
  /// below) would immediately overwrite a locally-seeded `inlineError` back
  /// to this fresh provider's own null `errorMessage`.
  late final LoginProvider _provider;

  /// Control when to show validation messages
  bool _shouldValidate = false;

  /// Track field-level errors
  /// Whether the server URL field is currently in an error state.
  bool urlHasError = false;
  /// Whether the database field is currently in an error state.
  bool dbHasError = false;

  /// General/inline error shown under fields
  String? inlineError;

  /// Debounce timer for auto-fetching databases on URL change
  Timer? _urlDebounce;
  /// Suppress auto-fetch while waiting for explicit suggestion selection
  bool _awaitingSuggestionSelection = false;

  @override
  void initState() {
    super.initState();
    _provider = LoginProvider();
    if (widget.initialErrorMessage != null) {
      inlineError = widget.initialErrorMessage;
      _provider.errorMessage = widget.initialErrorMessage;
    }
    _databaseFadeController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _databaseFadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _databaseFadeController,
      curve: Curves.easeInOut,
    ));


  }

  @override
  void dispose() {
    _urlDebounce?.cancel();
    _databaseFadeController.dispose();
    _provider.dispose();
    super.dispose();
  }

  /// Handle database field animation when databases are fetched
  void _handleDatabaseFetch(LoginProvider provider) {
    if (provider.urlCheck && provider.dropdownItems.isNotEmpty) {

      _databaseFadeController.forward();
    } else if (!provider.urlCheck || provider.dropdownItems.isEmpty) {
      _databaseFadeController.reverse();
    }
  }

  /// Navigate to credentials screen
  Future<void> _goToCredentials(LoginProvider provider) async {
    final url = provider.getFullUrl();
    if (!await _confirmInsecureServer(url)) return;
    if (!mounted) return;
    Navigator.push(
      context,
      dynamicRoute(
        context,
        CredentialsScreen(
          url: url,
          database: provider.database!,
          isAddingAccount: widget.isAddingAccount,
        ),
      ),
    );
  }

  /// Preference key of the plain-HTTP servers the user has accepted.
  static const _acceptedInsecureServersKey = 'accepted_insecure_servers';

  /// For a plain `http://` [url], asks the user to accept that the password
  /// and data will travel unencrypted before the password can be entered.
  ///
  /// The answer is remembered per server, so signing in again to the same
  /// server doesn't ask twice. Returns true for `https://` servers and for an
  /// accepted `http://` server.
  Future<bool> _confirmInsecureServer(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http') return true;

    final origin = '${uri.scheme}://${uri.authority}';
    final prefs = await SharedPreferences.getInstance();
    final accepted =
        prefs.getStringList(_acceptedInsecureServersKey) ?? const <String>[];
    if (accepted.contains(origin)) return true;
    if (!mounted) return false;

    final confirmed = await CommonDialog.confirm(
      context,
      title: 'Connection not secure',
      message:
          '${uri.authority} uses HTTP, so your password and all data are sent '
          'unencrypted and can be read by anyone on the same network. '
          'Continue only if this server is on a network you trust.',
      confirmText: 'I Understand',
      cancelText: 'Cancel',
      icon: HugeIcons.strokeRoundedAlert02,
      centered: true,
    );
    if (confirmed != true) return false;

    await prefs.setStringList(
      _acceptedInsecureServersKey,
      [...accepted, origin],
    );
    return true;
  }

  /// Check if user can proceed to credentials
  bool _canProceedToCredentials(LoginProvider provider) {
    return provider.urlController.text.trim().isNotEmpty &&
        provider.database != null &&
        provider.database!.isNotEmpty &&
        !provider.isLoadingDatabases &&
        provider.urlCheck;
  }

  /// Builds the server URL field with autocomplete, the animated database dropdown, the inline error and the Next button.
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _provider,
      child: Consumer<LoginProvider>(
        builder: (context, provider, child) {
          // Handle database field animation
          _handleDatabaseFetch(provider);

          // Sync inlineError with provider.errorMessage -- only ever
          // FORWARD (a new/updated message), never to null. A silent
          // background fetch (e.g. auto-restoring the last-used server on
          // this screen's very first build) clearing `errorMessage` back
          // to null used to wipe out a deliberately-seeded message (like
          // "this database has expired", shown via `initialErrorMessage`)
          // before the user had any chance to read it. Clearing it for a
          // real reason already happens explicitly wherever the user
          // edits the URL/database themselves (see the onChanged handlers
          // below), so nothing here actually depended on the null case.
          if (!provider.isLoadingDatabases &&
              provider.errorMessage != null &&
              provider.errorMessage != inlineError) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                inlineError = provider.errorMessage;
              });
            });
          }

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              FocusScope.of(context).unfocus();   /// removes focus from text fields
            },
            child: LoginLayout(
              title: 'Sign In',
              subtitle: 'Configure your server connection',
              child: Form(
                key: provider.formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Server URL field with custom autocomplete
                    _CustomAutocompleteField(
                      controller: provider.urlController,
                      suggestions: provider.previousUrls,
                      enableSuggestions: !provider.isLoadingDatabases &&
                          !(provider.urlCheck && provider.dropdownItems.isNotEmpty),
                      onSuggestionSelected: (String selection) {
                        // Use the new helper method to separate protocol and domain
                        provider.setUrlFromFullUrl(selection);
            
                        // Immediately seed this URL into history so it persists for future launches
                        provider.seedUrlToHistory(selection);
            
                        // Get the domain part for validation
                        final domain = provider.extractDomain(selection);
            
                        setState(() {
                          urlHasError = domain.isEmpty;
                          // Resume auto-fetching now that user explicitly selected a suggestion
                          _awaitingSuggestionSelection = false;
                        });
            
                        if (domain.trim().isNotEmpty) {
                          _urlDebounce?.cancel();
                          if (!provider.isLoadingDatabases &&
                              provider.isValidUrl(domain)) {
                            setState(() {
                              dbHasError = false;
                              inlineError = null;
                              _shouldValidate = false;
                            });
                            provider.formKey.currentState?.validate();
                            provider.fetchDatabaseList();
                          }
                        }
                      },
                      child: LoginUrlTextField(
                        controller: provider.urlController,
                        hint: 'Enter Server Address',
                        prefixIcon: Icons.dns,
                        enabled: !provider.disableFields,
                        hasError: urlHasError,
                        selectedProtocol: provider.selectedProtocol,
                        isLoading: provider.isLoadingDatabases,
                        onProtocolAutoDetected: () {
                          // A full URL with protocol was typed/pasted; trigger immediate DB fetch
                          // Normalize current field state and run fetch without requiring suggestion selection
                          setState(() {
                            _awaitingSuggestionSelection = false;
                            inlineError = null;
                            dbHasError = false;
                            _shouldValidate = false;
                          });
                          _urlDebounce?.cancel();
                          final trimmed = provider.urlController.text.trim();
                          if (trimmed.isNotEmpty && provider.isValidUrl(trimmed)) {
                            provider.formKey.currentState?.validate();
                            provider.fetchDatabaseList();
                          }
                        },
                        autovalidateMode: _shouldValidate
                            ? AutovalidateMode.onUserInteraction
                            : AutovalidateMode.disabled,
                        validator: (value) {
                          if (provider.isLoadingDatabases || !_shouldValidate) {
                            return null;
                          }
                          if (value == null || value.isEmpty) {
                            return 'Server URL is required';
                          }
                          return null;
                        },
                        onChanged: (val) {
                          // Don't set controller.text here as it causes cursor to jump
                          // The controller already has the correct value from user input
            
                          final newUrlHasError = val.isEmpty;
                          if (urlHasError != newUrlHasError ||
                              dbHasError ||
                              inlineError != null ||
                              _shouldValidate) {
                            setState(() {
                              urlHasError = newUrlHasError;
                              dbHasError = false;
                              inlineError = null;
                              _shouldValidate = false;
                            });
                            provider.formKey.currentState?.validate();
                          }
            
                          // Debounced auto-fetch of databases
                          _urlDebounce?.cancel();
                          final trimmed = val.trim();
                          if (trimmed.isEmpty) {
                            provider.fetchDatabaseList();
                          } else {
                            _urlDebounce =
                                Timer(const Duration(milliseconds: 700), () {
                              if (!mounted) return;
                              if (_awaitingSuggestionSelection) {
                                // Wait for suggestion selection before fetching
                                return;
                              }
                              if (provider.isValidUrl(trimmed)) {
                                if (dbHasError || inlineError != null) {
                                  setState(() {
                                    dbHasError = false;
                                    inlineError = null;
                                  });
                                  provider.formKey.currentState?.validate();
                                }
                                provider.fetchDatabaseList();
                              }
                            });
                          }
                        },
                        onProtocolChanged: (protocol) {
                          provider.setProtocol(protocol);
                          // Re-fetch databases when protocol changes if URL is valid
                          final trimmed = provider.urlController.text.trim();
                          if (trimmed.isNotEmpty &&
                              provider.isValidUrl(trimmed)) {
                            _urlDebounce?.cancel();
                            _urlDebounce =
                                Timer(const Duration(milliseconds: 300), () {
                              if (!mounted) return;
                              if (_awaitingSuggestionSelection) {
                                // Do not fetch while waiting for suggestion selection
                                return;
                              }
                              provider.fetchDatabaseList();
                            });
                          }
                        },
                      ),
                    ),
                    // Plain-HTTP servers are allowed only on a LAN or VPN
                    // (see ServerUrlPolicy); the password then travels
                    // unencrypted.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: provider.selectedProtocol == 'http://'
                          ? const _InsecureConnectionWarning()
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 16),
            
                    // Animated Database dropdown
                    AnimatedBuilder(
                      animation: _databaseFadeAnimation,
                      builder: (context, child) {
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          height: _databaseFadeAnimation.value > 0 ? null : 0,
                          child: Opacity(
                            opacity: _databaseFadeAnimation.value,
                            child: Transform.translate(
                              offset: Offset(
                                  0, (1 - _databaseFadeAnimation.value) * -20),
                              child: Column(
                                children: [
                                  LoginDropdownField(
                                    hint: provider.isLoadingDatabases
                                        ? 'Loading...'
                                        : provider.errorMessage != null
                                            ? 'Unable to load'
                                            : 'Database',
                                    value: provider.database,
                                    items: provider.urlCheck &&
                                            provider.dropdownItems.isNotEmpty
                                        ? provider.dropdownItems
                                        : [],
                                    onChanged: (provider.disableFields ||
                                            provider.isLoadingDatabases)
                                        ? null
                                        : (val) {
                                            provider.setDatabase(val);
                                            setState(() {
                                              dbHasError =
                                                  (val == null || val.isEmpty);
                                              inlineError = null;
                                            });
                                            provider.formKey.currentState
                                                ?.validate();
                                          },
                                    validator: (value) {
                                      if (provider.isLoadingDatabases ||
                                          !_shouldValidate) {
                                        return null;
                                      }
                                      if (value == null || value.isEmpty) {
                                        return 'Database is required';
                                      }
                                      return null;
                                    },
                                    hasError: dbHasError,
                                    autovalidateMode: _shouldValidate
                                        ? AutovalidateMode.onUserInteraction
                                        : AutovalidateMode.disabled,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            
                    // Error display
                    LoginErrorDisplay(error: inlineError),
            
                    // Next Button
                    LoginButton(
                      text: 'Next',
                      onPressed: _canProceedToCredentials(provider)
                          ? () => _goToCredentials(provider)
                          : null,
                      disabledBackgroundColor: Colors.black.withValues(alpha: 0.2),
                      disabledForegroundColor: Colors.white,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Wraps a text field and shows a floating list of previously used server URLs below it while it has focus.
///
/// The suggestion list is rendered in an [OverlayEntry] anchored with a [LayerLink].
class _CustomAutocompleteField extends StatefulWidget {
  /// Controller of the wrapped field, watched to filter suggestions as the user types.
  final TextEditingController controller;
  /// Full list of known server URLs to filter from.
  final List<String> suggestions;
  /// Called with the chosen suggestion when the user taps one.
  final Function(String) onSuggestionSelected;
  /// The text field the suggestions are attached to.
  final Widget child;
  /// When false, suggestions are suppressed and any open overlay is closed (e.g. while databases load).
  final bool enableSuggestions;

  const _CustomAutocompleteField({
    required this.controller,
    required this.suggestions,
    required this.onSuggestionSelected,
    required this.child,
    this.enableSuggestions = true,
  });

  @override
  State<_CustomAutocompleteField> createState() =>
      _CustomAutocompleteFieldState();
}

/// State for [_CustomAutocompleteField]; manages focus, filtering and the suggestion overlay lifecycle.
class _CustomAutocompleteFieldState extends State<_CustomAutocompleteField> {
  /// Whether there is at least one suggestion matching the current text.
  bool _showSuggestions = false;
  /// Suggestions that match the current text.
  List<String> _filteredSuggestions = [];
  /// Focus node of the wrapped field; the overlay is shown only while it has focus.
  late FocusNode _focusNode;
  /// Current suggestion overlay, or null when none exists.
  OverlayEntry? _overlayEntry;
  /// True only after the entry has been physically inserted into the Overlay tree.
  bool _overlayInserted = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  /// Refreshes or hides the suggestion overlay when the suggestion list or the enabled flag changes.
  @override
  void didUpdateWidget(_CustomAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Update suggestions when the suggestions list changes
    if (oldWidget.suggestions != widget.suggestions) {
      if (_focusNode.hasFocus) {
        // Defer updates to after the current frame to avoid modifying the tree during build
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (!widget.enableSuggestions) {
            _hideSuggestions();
            return;
          }
          _updateSuggestions();
          if (_filteredSuggestions.isNotEmpty && _overlayEntry == null) {
            _showSuggestionsOverlay();
          } else if (_overlayEntry != null) {
            // Safely request overlay rebuild after frame
            try {
              _overlayEntry!.markNeedsBuild();
            } catch (_) {}
          }
        });
      }
    }

    // If suggestions were enabled and now disabled, hide overlay immediately
    if (oldWidget.enableSuggestions && !widget.enableSuggestions) {
      _hideSuggestions();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _focusNode.dispose();
    _removeOverlay();
    super.dispose();
  }

  /// Shows matching suggestions when the field gains focus and hides them when it loses it.
  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      if (!widget.enableSuggestions) return;
      _updateSuggestions();
      if (_filteredSuggestions.isNotEmpty) {
        _showSuggestionsOverlay();
      }
    } else {
      _hideSuggestions();
    }
  }


  /// Re-filters suggestions on every text change and rebuilds or removes the overlay accordingly.
  void _onTextChanged() {
    if (_focusNode.hasFocus) {
      if (!widget.enableSuggestions) {
        _hideSuggestions();
        return;
      }
      _updateSuggestions();
      if (_overlayEntry != null) {
        if (_showSuggestions && _filteredSuggestions.isNotEmpty) {
          _overlayEntry!.markNeedsBuild();
        } else {
          // Hide overlay if no suggestions
          _removeOverlay();
        }
      }
    }
  }

  /// Recomputes [_filteredSuggestions] from the current text and updates the overlay.
  ///
  /// When the text has a protocol, entries must start with it; otherwise the domain
  /// part is compared by prefix first and then by substring.
  void _updateSuggestions() {
    final text = widget.controller.text.toLowerCase().trim();

    if (!widget.enableSuggestions) {
      _filteredSuggestions = [];
      if (!mounted) return;
      setState(() {
        _showSuggestions = false;
      });
      _removeOverlay();
      return;
    }

    if (text.isEmpty) {
      _filteredSuggestions = List.from(widget.suggestions);
    } else {
      _filteredSuggestions = widget.suggestions.where((suggestion) {
        final suggestionLower = suggestion.toLowerCase();

        // If user typed a protocol, use startsWith on full string
        if (text.startsWith('http://') || text.startsWith('https://')) {
          return suggestionLower.startsWith(text);
        }

        // Otherwise, compare by domain portion (ignore protocol), startsWith
        final textDomain = _extractDomainFromUrl(text);
        final suggestionDomain = _extractDomainFromUrl(suggestionLower);
        if (suggestionDomain.startsWith(textDomain)) {
          return true;
        }

        // As a fallback, do a contains match on full suggestion
        return suggestionLower.contains(textDomain);
      }).toList();
    }


    for (int i = 0; i < _filteredSuggestions.length; i++) {

    }


    if (!mounted) return;
    setState(() {
      _showSuggestions = _filteredSuggestions.isNotEmpty;
    });

    // Force overlay rebuild or hide it
    if (_overlayEntry != null) {
      if (_filteredSuggestions.isEmpty) {
        _removeOverlay();
      } else {
        try {
          _overlayEntry!.markNeedsBuild();
        } catch (_) {}
      }
    } else if (_filteredSuggestions.isNotEmpty) {
      _showSuggestionsOverlay();
    }
  }

  /// Returns [url] without its leading `http://` or `https://`.
  String _extractDomainFromUrl(String url) {
    if (url.startsWith('https://')) {
      return url.substring(8);
    } else if (url.startsWith('http://')) {
      return url.substring(7);
    }
    return url;
  }

  /// Creates the suggestion overlay and inserts it after the current frame.
  ///
  /// All theme values and callbacks are captured before building the entry so its
  /// builder never holds a live [BuildContext], which would otherwise leave stale
  /// inherited-widget dependents behind.
  void _showSuggestionsOverlay() {
    if (_filteredSuggestions.isEmpty || !widget.enableSuggestions) {
      return;
    }

    if (_overlayEntry != null) {
      return;
    }


    // ── Snapshot everything from context/state NOW, BEFORE creating the
    // OverlayEntry.  The builder must NOT close over live references to this
    // state or its BuildContext; otherwise deactivated InheritedElements keep
    // _dependents alive and Flutter throws '_dependents.isEmpty'.
    final renderBox = context.findRenderObject() as RenderBox?;
    final double fieldWidth =
        renderBox?.size.width ?? (MediaQuery.of(context).size.width - 48);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color backgroundColor = isDark ? AppColors.popupDark : Colors.white;
    final Color textColor = isDark ? Colors.white : Colors.black87;
    final Color hoverColor =
        isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.05);
    final Color borderColor =
        isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.1);

    // Snapshot the list so the builder never reads live mutable state.
    final List<String> snapshotSuggestions = List.unmodifiable(_filteredSuggestions);

    // Snapshot plain Dart references (no BuildContext dependency).
    final onSelected = widget.onSuggestionSelected;
    final hideFn = _hideSuggestions;
    final focusNode = _focusNode;
    final layerLink = _layerLink;

    _overlayEntry = OverlayEntry(
      builder: (_) => Positioned(
        width: fieldWidth,
        child: CompositedTransformFollower(
          link: layerLink,
          showWhenUnlinked: false,
          offset: const Offset(0, 60),
          child: Material(
            elevation: 12.0,
            color: backgroundColor,
            borderRadius: BorderRadius.circular(12),
            shadowColor: Colors.black.withOpacity(0.2),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor, width: 1),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  shrinkWrap: true,
                  itemCount: snapshotSuggestions.length,
                  itemBuilder: (_, index) {
                    final suggestion = snapshotSuggestions[index];
                    return InkWell(
                      onTap: () {
                        onSelected(suggestion);
                        hideFn();
                        focusNode.unfocus();
                      },
                      hoverColor: hoverColor,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                suggestion,
                                style: GoogleFonts.manrope(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: textColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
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
    );

    // Defer insertion to post-frame to avoid build-time modifications.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayEntry == null) return;
      // If _hideSuggestions was called before this post-frame ran, bail out.
      if (_overlayInserted) return;
      final overlayState = Overlay.maybeOf(context);
      if (overlayState != null && overlayState.mounted) {
        overlayState.insert(_overlayEntry!);
        _overlayInserted = true;
      } else {
        // Insertion skipped — discard so _removeOverlay won't try to remove it.
        _overlayEntry = null;
      }
    });
  }

  /// Removes the suggestion overlay and clears the visible flag.
  void _hideSuggestions() {
    _removeOverlay();
    if (mounted) {
      setState(() {
        _showSuggestions = false;
      });
    }
  }

  /// Removes the overlay entry if it was inserted, or just disposes it if it never was.
  void _removeOverlay() {
    final entry = _overlayEntry;
    _overlayEntry = null;
    if (entry != null && _overlayInserted) {
      try {
        entry.remove();
      } catch (e) {
      }
    } else if (entry != null) {
      // Entry was created but never inserted — just dispose it.
      try {
        entry.dispose();
      } catch (_) {}
    }
    _overlayInserted = false;
  }

  /// Link between the wrapped field (target) and the suggestion overlay (follower).
  final LayerLink _layerLink = LayerLink();

  /// Builds the wrapped field as the anchor for the suggestion overlay and tracks its focus.
  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: Focus(
        focusNode: _focusNode,
        child: widget.child,
      ),
    );
  }
}

/// Notice shown under the server address when it uses plain `http://`:
/// the connection, including the password, is not encrypted.
class _InsecureConnectionWarning extends StatelessWidget {
  /// Creates the warning.
  const _InsecureConnectionWarning();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: AppColors.statusOrange,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'This connection is not secure (HTTP): your password and data '
              'are sent unencrypted. HTTP is accepted only for servers on a '
              'local network or VPN; use HTTPS for anything else.',
              style: GoogleFonts.manrope(
                fontSize: 12,
                height: 1.35,
                color: AppColors.statusOrange,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
