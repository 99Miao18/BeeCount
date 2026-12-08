/// Base exception for all cloud sync errors
class CloudSyncException implements Exception {
  final String message;
  final dynamic originalError;

  CloudSyncException(this.message, [this.originalError]);

  @override
  String toString() {
    if (originalError != null) {
      return 'CloudSyncException: $message (Original error: $originalError)';
    }
    return 'CloudSyncException: $message';
  }
}

/// Thrown when user is not authenticated
class CloudNotAuthenticatedException extends CloudSyncException {
  CloudNotAuthenticatedException([String? message])
      : super(message ?? 'User not authenticated');
}

/// Thrown when cloud service configuration is invalid
class CloudConfigurationException extends CloudSyncException {
  CloudConfigurationException(String message, [dynamic error])
      : super(message, error);
}

/// Thrown when storage operations fail
class CloudStorageException extends CloudSyncException {
  CloudStorageException(String message, [dynamic error])
      : super(message, error);
}

/// Thrown when authentication operations fail
class CloudAuthException extends CloudSyncException {
  /// HTTP status from the auth endpoint when the failure came from a
  /// response (null for local/parse failures).
  ///
  /// 400/401 mean the refresh token is unrecoverable — the stored session
  /// must be dropped. 5xx / 429 / 408 are temporary and must NOT drop it.
  final int? statusCode;

  CloudAuthException(String message, [dynamic error, this.statusCode])
      : super(message, error);
}

/// Thrown when the server cannot be reached at all: DNS/socket failure,
/// connect timeout, or response timeout.
///
/// Deliberately NOT a subclass of [CloudAuthException]: an unreachable
/// network says nothing about whether the stored credentials are valid,
/// so callers must keep the session instead of clearing it. This is the
/// case that used to wipe the session on a flaky Wi-Fi and leave the UI
/// stuck on `User not authenticated`.
class CloudNetworkException extends CloudSyncException {
  /// True when the failure was a timeout rather than an immediate
  /// connection error (e.g. the OS routed the request to a network that
  /// cannot reach the server).
  final bool isTimeout;

  CloudNetworkException(
    String message, {
    this.isTimeout = false,
    dynamic error,
  }) : super(message, error);

  @override
  String toString() => isTimeout
      ? 'CloudNetworkException: $message (timeout)'
      : 'CloudNetworkException: $message';
}

/// Thrown when a temporary network or upstream server outage prevents
/// completing a cloud request (for example refreshing an access token offline)
/// without invalidating the user's local session.
class CloudNetworkException extends CloudSyncException {
  CloudNetworkException(String message, [dynamic error])
      : super(message, error);
}
