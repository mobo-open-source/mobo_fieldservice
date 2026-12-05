/// Centralized application exceptions for consistent error handling.
abstract class AppException implements Exception {
  /// Human-readable description, safe to show to the user.
  final String message;
  /// Optional machine-readable error code.
  final String? code;
  /// The underlying error that triggered this exception, kept for logging.
  final Object? cause;
  AppException(this.message, {this.code, this.cause});
  @override
  String toString() => '$runtimeType: $message';
}

/// The device's connection failed or timed out before the server answered.
class NetworkException extends AppException {
  NetworkException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// The server could not be reached or reported a failure.
class ServerException extends AppException {
  ServerException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// The session is missing, expired or rejected, so the user must sign in again.
class AuthException extends AppException {
  AuthException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// The input was rejected as invalid.
class ValidationException extends AppException {
  ValidationException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}

/// Fallback for errors that do not match any other category.
class UnknownException extends AppException {
  UnknownException(String message, {String? code, Object? cause})
      : super(message, code: code, cause: cause);
}
