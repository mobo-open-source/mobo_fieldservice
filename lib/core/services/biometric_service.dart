import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Outcome of a biometric authentication attempt. Carries the specific,
/// human-readable reason for a failure (courtesy of
/// [BiometricService.getErrorMessage]) instead of collapsing every failure
/// mode into a bare `false` the way [BiometricService.authenticateWithBiometrics]
/// used to -- a device with the fingerprint sensor supported but nothing
/// enrolled (`NotEnrolled`), one that's locked out from too many attempts
/// (`LockedOut`), and a user simply cancelling the prompt all used to show
/// the exact same generic "not enabled" message, which was actively wrong
/// for the enrollment case (the setting truly is available, it's the
/// device that has nothing enrolled yet).
class BiometricAuthResult {
  /// Whether the user was authenticated.
  final bool success;
  /// User-readable reason for the failure, or null on success.
  final String? errorMessage;

  /// Private constructor; use [BiometricAuthResult.success] or [BiometricAuthResult.failure].
  const BiometricAuthResult._({required this.success, this.errorMessage});

  /// Creates a successful result.
  factory BiometricAuthResult.success() =>
      const BiometricAuthResult._(success: true);

  /// Creates a failed result carrying [message].
  factory BiometricAuthResult.failure(String message) =>
      BiometricAuthResult._(success: false, errorMessage: message);
}

/// Service for handling biometric authentication
/// Provides methods for checking availability, enabling/disabling, and authenticating
class BiometricService {
  /// Lazily created `local_auth` plugin instance.
  static LocalAuthentication? _localAuth;
  /// Whether [_localAuth] has been created.
  static bool _isInitialized = false;

  /// Creates [_localAuth] on first use.
  static Future<void> _ensureInitialized() async {
    if (!_isInitialized) {
      _localAuth = LocalAuthentication();
      _isInitialized = true;
    }
  }

  /// Check if biometric authentication is available on the device
  static Future<bool> isBiometricAvailable() async {
    try {
      await _ensureInitialized();

      if (_localAuth == null) {
        return false;
      }

      final bool isDeviceSupported = await _localAuth!.isDeviceSupported();

      if (!isDeviceSupported) {
        return false;
      }

      final bool canCheckBiometrics = await _localAuth!.canCheckBiometrics;

      return canCheckBiometrics;
    } on PlatformException catch (e) {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Get list of available biometric types on the device
  static Future<List<BiometricType>> getAvailableBiometrics() async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) return [];

      return await _localAuth!.getAvailableBiometrics();
    } catch (e) {
      return [];
    }
  }

  /// Check if biometric authentication is enabled in app settings
  static Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('biometric_enabled') ?? false;
  }

  /// Enable or disable biometric authentication in app settings
  static Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('biometric_enabled', enabled);
  }

  /// Perform biometric authentication.
  ///
  /// Returns the specific reason for a failure (via [getErrorMessage])
  /// rather than a bare `false` -- callers should show
  /// `result.errorMessage` instead of inventing their own generic message,
  /// so "nothing enrolled on this device" and "too many failed attempts"
  /// aren't both reported as if the feature were simply switched off.
  static Future<BiometricAuthResult> authenticateWithBiometrics({
    String reason = 'Please authenticate to access the app',
  }) async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) {
        return BiometricAuthResult.failure(
          'Biometric authentication is not available on this device',
        );
      }

      final bool isAvailable = await isBiometricAvailable();
      if (!isAvailable) {
        return BiometricAuthResult.failure(
          'Biometric authentication is not available on this device',
        );
      }

      final bool didAuthenticate = await _localAuth!.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,

          // Allow PIN/Pattern as fallback
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );

      return didAuthenticate
          ? BiometricAuthResult.success()
          : BiometricAuthResult.failure(
              'Authentication was cancelled or did not match',
            );
    } on PlatformException catch (e) {
      return BiometricAuthResult.failure(getErrorMessage(e));
    } catch (e) {
      return BiometricAuthResult.failure(
        'Biometric authentication failed. Please try again.',
      );
    }
  }

  /// Get human-readable name for biometric type
  static String getBiometricTypeName(BiometricType type) {
    switch (type) {
      case BiometricType.face:
        return 'Face ID';
      case BiometricType.fingerprint:
        return 'Fingerprint';
      case BiometricType.iris:
        return 'Iris';
      case BiometricType.weak:
        return 'PIN/Pattern';
      case BiometricType.strong:
        return 'Strong Biometric';
    }
  }

  /// Get list of available biometric type names
  static Future<List<String>> getAvailableBiometricNames() async {
    final types = await getAvailableBiometrics();
    return types.map((type) => getBiometricTypeName(type)).toList();
  }

  /// Check if biometric prompt should be shown
  /// Returns true if biometric is enabled and available
  static Future<bool> shouldPromptBiometric() async {
    try {
      final isEnabled = await isBiometricEnabled();
      if (!isEnabled) {
        return false;
      }

      final isAvailable = await isBiometricAvailable();
      return isAvailable;
    } catch (e) {
      return false;
    }
  }

  /// Get user-friendly error message for biometric errors
  static String getErrorMessage(PlatformException e) {
    switch (e.code) {
      case 'NotAvailable':
        return 'Biometric authentication is not available on this device';
      case 'NotEnrolled':
        return 'No biometric credentials enrolled. Please set up biometric authentication in your device settings';
      case 'LockedOut':
        return 'Too many failed attempts. Please try again later';
      case 'PermanentlyLockedOut':
        return 'Biometric authentication is locked. Please use your device password';
      case 'PasscodeNotSet':
        return 'Please set up a device passcode first';
      case 'OtherOperatingSystem':
        return 'Biometric authentication is not supported on this platform';
      default:
        return 'Biometric authentication failed: ${e.message ?? 'Unknown error'}';
    }
  }

  /// Initialize the biometric service
  static Future<void> initialize() async {
    try {
      await _ensureInitialized();
      // Pre-initialize the local auth instance
      await _localAuth?.isDeviceSupported();
    } catch (e) {}
  }
}
