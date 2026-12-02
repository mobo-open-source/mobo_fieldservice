import 'package:flutter/material.dart';
import '../../core/services/offline_error_handler.dart';

/// A widget that wraps the app and listens to connectivity changes globally.
/// Shows snackbar notifications when connectivity changes occur.
class ConnectivityListenerWidget extends StatefulWidget {
  /// The widget tree to wrap, normally the whole app.
  final Widget child;

  const ConnectivityListenerWidget({super.key, required this.child});

  @override
  State<ConnectivityListenerWidget> createState() =>
      _ConnectivityListenerWidgetState();
}

/// State for [ConnectivityListenerWidget]; keeps the shared offline handler
/// supplied with a current [BuildContext].
class _ConnectivityListenerWidgetState
    extends State<ConnectivityListenerWidget> {
  /// After the first frame, initialises [OfflineErrorHandler] with this context.
  @override
  void initState() {
    super.initState();
    // Initialize the offline error handler with context
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OfflineErrorHandler.instance.initialize(context);
      }
    });
  }

  /// Hands the refreshed context to [OfflineErrorHandler] whenever dependencies
  /// change, so notifications keep a valid context.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Update context when dependencies change (e.g., navigation)
    OfflineErrorHandler.instance.updateContext(context);
  }

  /// Leaves the app-wide handler alone; it is a singleton that outlives this widget.
  @override
  void dispose() {
    // Note: We don't dispose the singleton here as it's used app-wide
    // It will be disposed when the app is closed
    super.dispose();
  }

  /// Returns the wrapped child unchanged.
  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
