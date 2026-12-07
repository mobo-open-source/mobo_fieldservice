import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Full-area error state for connection problems: an icon, a title, a message
/// and an optional Retry button.
///
/// Uses a "Server Unreachable" variant when [serverUnreachable] is set, and
/// [customMessage] replaces the default text.
class ConnectionStatusWidget extends StatelessWidget {
  /// Whether to show the server-unreachable variant instead of a generic error.
  final bool serverUnreachable;
  /// Called when Retry is tapped; the button is hidden when null.
  final VoidCallback? onRetry;
  /// Message to show instead of the default one.
  final String? customMessage;

  const ConnectionStatusWidget({
    super.key,
    this.serverUnreachable = false,
    this.onRetry,
    this.customMessage,
  });

  /// Builds the centred error content inside a scroll view, so a long
  /// [customMessage] can never overflow.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Wrapped in a scroll view -- with a `ConstrainedBox` forcing at least
    // the viewport's own height, so short messages still center exactly
    // as before -- as a hard guarantee against overflow. `customMessage`
    // can be an arbitrary caught-exception string (e.g. a verbose Odoo
    // server error, which often embeds a full Python traceback), and this
    // widget has no control over how long that turns out to be.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.red[900]!.withOpacity(0.2)
                            : Colors.red[50],
                        shape: BoxShape.circle,
                      ),
                      child: HugeIcon(
                        icon: serverUnreachable
                            ? HugeIcons.strokeRoundedWifiDisconnected02
                            : HugeIcons.strokeRoundedAlert02,
                        size: 40,
                        color: isDark ? Colors.red[300] : Colors.red[700],
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      serverUnreachable
                          ? 'Server Unreachable'
                          : 'Connection Error',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      customMessage ??
                          (serverUnreachable
                              ? 'Unable to connect to the server.\nPlease check your internet connection.'
                              : 'Something went wrong.\nPlease try again.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.grey[400] : Colors.grey[600],
                        height: 1.5,
                      ),
                    ),
                    if (onRetry != null) ...[
                      const SizedBox(height: 32),
                      ElevatedButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh, size: 20),
                        label: const Text('Retry'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Theme.of(context).primaryColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 32,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
