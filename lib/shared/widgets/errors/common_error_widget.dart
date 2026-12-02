import 'package:flutter/material.dart';
import '../../../core/exceptions/odoo_error_mapper.dart';
import '../empty_state.dart';

/// Common error widget with Lottie animation for better UX
/// Can be used across the app for consistent error display
/// Error placeholder built on [EmptyState], shown with an error (or empty)
/// animation, a message and an optional Retry/Refresh button.
///
/// [errorType] only decides which animation and button label are used.
class CommonErrorWidget extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onContactSupport;
  final ErrorType errorType;

  const CommonErrorWidget({
    super.key,
    required this.title,
    required this.message,
    this.onRetry,
    this.onContactSupport,
    this.errorType = ErrorType.general,
  });

  /// For a load that failed with [error]: Odoo's message made readable
  /// (see [OdooErrorMapper]), titled by what went wrong -- a module that
  /// isn't installed, the connection, the selected companies -- else
  /// [title].
  factory CommonErrorWidget.forError({
    required String title,
    required Object error,
    VoidCallback? onRetry,
  }) {
    final message = error is String
        ? error
        : OdooErrorMapper.toUserMessage(error);
    if (OdooErrorMapper.isModuleMessage(message)) {
      return CommonErrorWidget(
        title: 'Module Not Installed',
        message: message.replaceFirst(RegExp(r'^Missing Module:\s*'), ''),
        errorType: ErrorType.moduleNotInstalled,
        onRetry: onRetry,
      );
    }
    if (message == OdooErrorMapper.companyMessage) {
      return CommonErrorWidget(
        title: 'Company Not Selected',
        message: message,
        onRetry: onRetry,
      );
    }
    if (message.startsWith('Cannot reach the server') ||
        message.startsWith('No internet')) {
      return CommonErrorWidget(
        title: 'No Connection',
        message: message,
        errorType: ErrorType.network,
        onRetry: onRetry,
      );
    }
    return CommonErrorWidget(title: title, message: message, onRetry: onRetry);
  }

  /// Factory for module not installed error
  /// Creates the error shown when a required Odoo module is not installed.
  ///
  /// Uses [customMessage] when given, otherwise a default message naming
  /// [moduleName].
  factory CommonErrorWidget.moduleNotInstalled({
    required String moduleName,
    String? customMessage,
    VoidCallback? onRetry,
    VoidCallback? onContactSupport,
  }) {
    return CommonErrorWidget(
      title: 'Module Not Installed',
      message:
          customMessage ??
          'The $moduleName module is not installed on your Odoo server. '
              'This feature requires the module to be installed by your administrator.',
      errorType: ErrorType.moduleNotInstalled,
      onRetry: onRetry,
      onContactSupport: onContactSupport,
    );
  }

  /// Factory for network error
  /// Creates the "No Connection" error, with [customMessage] overriding the
  /// default text.
  factory CommonErrorWidget.networkError({
    String? customMessage,
    VoidCallback? onRetry,
  }) {
    return CommonErrorWidget(
      title: 'No Connection',
      message:
          customMessage ??
          'Unable to connect to the server. Please check your internet connection and try again.',
      errorType: ErrorType.network,
      onRetry: onRetry,
    );
  }

  /// Factory for server error
  /// Creates the "Server Error" error, with [customMessage] overriding the
  /// default text.
  factory CommonErrorWidget.serverError({
    String? customMessage,
    VoidCallback? onRetry,
  }) {
    return CommonErrorWidget(
      title: 'Server Error',
      message:
          customMessage ??
          'Something went wrong on the server. Please try again later.',
      errorType: ErrorType.server,
      onRetry: onRetry,
    );
  }

  /// Factory for no data error
  /// Creates the neutral "No Data" placeholder; its action reads "Refresh"
  /// instead of "Retry".
  factory CommonErrorWidget.noData({
    String? customMessage,
    VoidCallback? onRetry,
  }) {
    return CommonErrorWidget(
      title: 'No Data',
      message: customMessage ?? 'No data available at the moment.',
      errorType: ErrorType.noData,
      onRetry: onRetry,
    );
  }

  /// Builds an [EmptyState] using the error animation, or the ghost animation
  /// for [ErrorType.noData].
  @override
  Widget build(BuildContext context) {
    final isError = errorType != ErrorType.noData;
    return EmptyState(
      lottieAsset: isError
          ? 'assets/lotties/Error 404.json'
          : 'assets/lotties/empty ghost.json',
      title: title,
      subtitle: message,
      actionLabel: onRetry != null ? (isError ? 'Retry' : 'Refresh') : null,
      onAction: onRetry,
    );
  }
}

/// Category of a [CommonErrorWidget], selecting its animation and button label.
enum ErrorType { moduleNotInstalled, network, server, noData, general }
