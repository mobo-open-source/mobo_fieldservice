import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../shared/widgets/loaders/loading_widget.dart';
import '../../../core/services/reset_password_service.dart';

/// Screen for initiating the password reset process via email.
class ResetPasswordScreen extends StatefulWidget {
  /// Server URL the reset request is sent to; null when unknown.
  final String? url;
  /// Database the account belongs to; null when unknown.
  final String? database;

  const ResetPasswordScreen({super.key, this.url, this.database});

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

/// State for [ResetPasswordScreen]; owns the email field, request state and the success animation.
class _ResetPasswordScreenState extends State<ResetPasswordScreen>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  /// Controller for the email / login field.
  final _emailController = TextEditingController();

  /// True while the reset request is in flight; disables the form and back navigation.
  bool _isLoading = false;
  /// Becomes true after the first submit so validation messages only show once attempted.
  bool _shouldValidate = false;
  /// Whether the email is empty or malformed, which tints the field's error icon.
  bool _emailHasError = false;
  /// Failure message shown above the Send button, or null.
  String? _errorMessage;
  /// Confirmation message returned by the server; when set, the success card replaces the form.
  String? _successMessage;

  /// Drives the fade / slide-in of the success card.
  late AnimationController _successAnimationController;
  /// Opacity animation of the success card.
  late Animation<double> _successFadeAnimation;
  /// Slide-up animation of the success card.
  late Animation<Offset> _successSlideAnimation;

  @override
  void initState() {
    super.initState();
    _successAnimationController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );

    _successFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _successAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    _successSlideAnimation =
        Tween<Offset>(begin: const Offset(0.0, 0.3), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _successAnimationController,
            curve: Curves.easeOutBack,
          ),
        );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _successAnimationController.dispose();
    super.dispose();
  }

  /// Validates the email and asks the server to send a password reset link.
  ///
  /// Shows the success card on success or an inline error otherwise, with matching
  /// haptic feedback. A result flagged `requiresWebView` only triggers haptics.
  Future<void> _sendResetEmail() async {
    FocusScope.of(context).unfocus();

    setState(() {
      _shouldValidate = true;
      _errorMessage = null;
      _successMessage = null;
    });

    final formValid = _formKey.currentState?.validate() ?? false;
    setState(() {
      _emailHasError =
          _emailController.text.trim().isEmpty ||
          !ResetPasswordService.isValidEmail(_emailController.text.trim());
    });

    if (!formValid) {
      await HapticFeedback.lightImpact();
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final result = await ResetPasswordService.sendResetPasswordEmail(
        serverUrl: widget.url ?? '',
        database: widget.database ?? '',
        login: _emailController.text.trim(),
      );

      if (!mounted) return;

      if (result['success'] == true) {
        setState(() {
          _successMessage = result['message'];
          _errorMessage = null;
        });
        _successAnimationController.forward();
        await HapticFeedback.selectionClick();
      } else if (result['requiresWebView'] == true) {
        await HapticFeedback.lightImpact();
      } else {
        setState(() {
          _errorMessage = result['message'];
          _successMessage = null;
        });
        await HapticFeedback.heavyImpact();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'An unexpected error occurred. Please try again.';
        _successMessage = null;
      });
      await HapticFeedback.heavyImpact();
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// Builds the screen: background, header, form or success state, and the back button.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenHeight = MediaQuery.of(context).size.height;

    return PopScope(
      canPop: !_isLoading,
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[950] : Colors.grey[50],
                  image: DecorationImage(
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

            SafeArea(child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24.0),
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _buildHeader(),
                            const SizedBox(height: 48),

                            if (_successMessage != null)
                              AnimatedBuilder(
                                animation: _successAnimationController,
                                builder: (context, child) {
                                  return SlideTransition(
                                    position: _successSlideAnimation,
                                    child: FadeTransition(
                                      opacity: _successFadeAnimation,
                                      child: _buildSuccessMessage(),
                                    ),
                                  );
                                },
                              ),

                            if (_successMessage == null) ...[
                              _buildForm(),
                            ] else ...[
                              const SizedBox(height: 32),
                              _buildBackToLoginButton(),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            )),

            Positioned(
              top: 24,
              left: 0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _isLoading ? null : () => Navigator.of(context).pop(),
                  borderRadius: BorderRadius.circular(32),
                  child: Container(
                    height: 64,
                    width: 64,
                    alignment: Alignment.center,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      color: _isLoading ? Colors.white54 : Colors.white,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the icon, title, instructions and server label at the top of the screen.
  Widget _buildHeader() {
    return Column(
      children: [
        HugeIcon(
          icon: HugeIcons.strokeRoundedLockPassword,
          color: Colors.white,
          size: 48,
        ),
        const SizedBox(height: 24),
        Text(
          'Reset Password',
          style: GoogleFonts.montserrat(
            fontSize: 28,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Text(
          'Enter your email address and we\'ll send you a link to reset your password',
          style: GoogleFonts.manrope(
            fontSize: 14,
            color: Colors.white70,
            height: 1.4,
            fontWeight: FontWeight.w400,
          ),
          textAlign: TextAlign.center,
        ),
        if (widget.url != null) ...[
          const SizedBox(height: 16),
          Text(
            'Server: ${widget.url}',
            style: GoogleFonts.manrope(
              fontSize: 12,
              color: Colors.white60,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  /// Builds the email field, the animated error row and the Send button.
  Widget _buildForm() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            enabled: !_isLoading,
            autovalidateMode: _shouldValidate
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            validator: (value) {
              if (!_shouldValidate) return null;
              if (value == null || value.trim().isEmpty) {
                return 'Email is required';
              }

              return null;
            },
            onChanged: (value) {
              setState(() {
                _emailHasError =
                    value.trim().isEmpty ||
                    !ResetPasswordService.isValidEmail(value.trim());
                if (_errorMessage != null) {
                  _errorMessage = null;
                }
              });
            },
            cursorColor: Colors.black,
            style: GoogleFonts.manrope(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: Colors.black,
            ),
            decoration: InputDecoration(
              hintText: 'Email Address',
              hintStyle: GoogleFonts.manrope(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: Colors.black.withOpacity(.4),
              ),
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 16, right: 12),
                child: HugeIcon(icon: HugeIcons.strokeRoundedMail01, size: 20),
              ),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 0, minHeight: 0),
              prefixIconColor: WidgetStateColor.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? Colors.black26
                    : Colors.black54,
              ),
              suffixIcon: _emailHasError
                  ? Padding(
                      padding: const EdgeInsets.only(right: 16, left: 12),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedMail01,
                        color: Colors.red,
                        size: 20,
                      ),
                    )
                  : null,
              suffixIconConstraints:
                  const BoxConstraints(minWidth: 0, minHeight: 0),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 16,
              ),
              errorStyle: const TextStyle(color: Colors.white),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.red[900]!, width: 1.0),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Colors.white, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 24),

          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: _errorMessage != null ? 48 : 0,
            child: _errorMessage != null
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(Icons.error, color: Colors.white, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: GoogleFonts.manrope(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : null,
          ),

          const SizedBox(height: 24),

          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isLoading ? null : _sendResetEmail,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.black.withOpacity(.75),
                disabledForegroundColor: Colors.white,
                overlayColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isLoading
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Sending',
                          style: GoogleFonts.manrope(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const LoadingWidget(
                          color: Colors.white,
                          size: 28,
                          variant: LoadingVariant.staggeredDots,
                        ),
                      ],
                    )
                  : Text(
                      'Send',
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the "Email Sent!" card showing the server's confirmation message.
  Widget _buildSuccessMessage() {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Icon(Icons.check_circle, color: Colors.green, size: 48),
          const SizedBox(height: 16),
          Text(
            'Email Sent!',
            style: GoogleFonts.montserrat(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _successMessage!,
            style: GoogleFonts.manrope(
              fontSize: 14,
              color: Colors.white70,
              height: 1.4,
              fontWeight: FontWeight.w400,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  /// Builds the button that leaves the screen after a successful request.
  Widget _buildBackToLoginButton() {
    return SizedBox(
      height: 48,
      child: ElevatedButton(
        onPressed: () => Navigator.of(context).pop(),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          disabledBackgroundColor: Colors.black.withOpacity(.75),
          disabledForegroundColor: Colors.white,
          overlayColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          'Back to Login',
          style: GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
