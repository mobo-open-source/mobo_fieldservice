import 'package:flutter/material.dart';
import '../empty_state.dart';

/// Common error widget with Lottie animation for better UX
/// Can be used across the app for consistent error display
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

  /// Factory for module not installed error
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

enum ErrorType { moduleNotInstalled, network, server, noData, general }
