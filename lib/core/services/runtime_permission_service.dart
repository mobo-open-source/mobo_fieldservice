import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../shared/widgets/dialogs/common_dialog.dart';

/// Requests runtime permissions (microphone, camera) and guides the user to system settings when they are permanently denied.
class RuntimePermissionService {
  /// Ensures microphone access, returning whether it is granted.
  ///
  /// Prompts when the permission is merely denied. When it is permanently denied
  /// and [showRationale] is true, shows a dialog offering to open app settings.
  static Future<bool> requestMicrophonePermission(
    BuildContext context, {
    bool showRationale = true,
  }) async {
    final status = await Permission.microphone.status;

    if (status.isGranted) {
      return true;
    }

    if (status.isDenied) {
      final result = await Permission.microphone.request();
      return result.isGranted;
    }

    if (status.isPermanentlyDenied) {
      if (showRationale && context.mounted) {
        await _showPermissionDialog(
          context,
          'Microphone Permission',
          'Voice search requires microphone access. Please enable it in settings.',
        );
      }
      return false;
    }

    return false;
  }

  /// Ensures camera access (used for barcode scanning), returning whether it is granted.
  ///
  /// Behaves like [requestMicrophonePermission], including the settings dialog
  /// for permanently denied state.
  static Future<bool> requestCameraPermission(
    BuildContext context, {
    bool showRationale = true,
  }) async {
    final status = await Permission.camera.status;

    if (status.isGranted) {
      return true;
    }

    if (status.isDenied) {
      final result = await Permission.camera.request();
      return result.isGranted;
    }

    if (status.isPermanentlyDenied) {
      if (showRationale && context.mounted) {
        await _showPermissionDialog(
          context,
          'Camera Permission',
          'Barcode scanning requires camera access. Please enable it in settings.',
        );
      }
      return false;
    }

    return false;
  }

  /// Shows a confirmation dialog titled [title] with [message] and opens the app settings page if the user accepts.
  static Future<void> _showPermissionDialog(
    BuildContext context,
    String title,
    String message,
  ) async {
    final shouldOpenSettings = await CommonDialog.confirm(
      context,
      title: title,
      message: message,
      confirmText: 'Open Settings',
      cancelText: 'Not Now',
    );

    if (shouldOpenSettings == true) {
      await openAppSettings();
    }
  }
}
