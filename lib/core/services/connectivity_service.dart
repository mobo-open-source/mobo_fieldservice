import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';

/// Centralized connectivity service to check device network status and real internet access.
class ConnectivityService {
  ConnectivityService._();
  /// Shared singleton instance.
  static final ConnectivityService instance = ConnectivityService._();

  /// Platform plugin reporting the network type (wifi, mobile, none).
  final Connectivity _connectivity = Connectivity();
  /// Broadcasts real internet reachability changes.
  final StreamController<bool> _internetController = StreamController<bool>.broadcast();
  /// Broadcasts changes in whether the monitored Odoo server is reachable.
  final StreamController<bool> _serverController = StreamController<bool>.broadcast();
  /// Last known result of the internet probe.
  bool _lastInternetReachable = false;
  /// Last known result of the server probe; optimistic until the first check.
  bool _lastServerReachable = true; // default optimistic until checked
  /// URL of the Odoo server being monitored, or null when none is set.
  String? _currentServerUrl;

  /// Listen to real internet reachability changes (not just network type)
  Stream<bool> get onInternetChanged => _internetController.stream;

  /// Listen to current server reachability changes. Emits true when reachable, false otherwise.
  Stream<bool> get onServerChanged => _serverController.stream;

  /// Starts monitoring connectivity: probes internet and server reachability
  /// now and again on every connectivity change.
  ///
  /// Each call registers a new listener, so call it once (see `AppEntry`).
  void startMonitoring() {
    // Initial probe
    _probeInternet();
    _probeServer();
    _connectivity.onConnectivityChanged.listen((List<ConnectivityResult> results) async {
      await _probeInternet();
      await _probeServer();
    });
  }

  /// Re-checks internet access and emits on [onInternetChanged] only when the state changed.
  Future<void> _probeInternet() async {
    final reachable = await hasInternetAccess();
    if (reachable != _lastInternetReachable) {
      _lastInternetReachable = reachable;
      _internetController.add(reachable);
    }
  }

  /// Re-checks whether the current server is reachable and emits on [onServerChanged] only when
  /// the state changed.
  ///
  /// When the internet is down the server is assumed unreachable without a network request.
  Future<void> _probeServer() async {
    final url = _currentServerUrl;
    if (url == null) return;
    // Only meaningful to probe server if we have internet
    if (!_lastInternetReachable) {
      // When internet is down, we implicitly consider server unreachable, but we don't spam stream unless state changes
      if (_lastServerReachable != false) {
        _lastServerReachable = false;
        _serverController.add(false);
      }
      return;
    }
    try {
      await ensureServerReachable(url);
      if (_lastServerReachable != true) {
        _lastServerReachable = true;
        _serverController.add(true);
      }
    } catch (_) {
      if (_lastServerReachable != false) {
        _lastServerReachable = false;
        _serverController.add(false);
      }
    }
  }

  /// Returns true if device has any network (wifi/mobile/ethernet)
  Future<bool> isNetworkAvailable() async {
    final List<ConnectivityResult> results = await _connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  /// DNS probe to confirm real internet access. Optionally specify host for enterprise networks.
  Future<bool> hasInternetAccess({String host = 'example.com'}) async {
    try {
      final result = await InternetAddress.lookup(host).timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// Ensures internet is reachable, else throws [NoInternetException].
  Future<void> ensureInternetOrThrow() async {
    final net = await isNetworkAvailable();
    if (!net) {
      throw NoInternetException('No network connection. Please check Wi‑Fi or mobile data.');
    }
    final online = await hasInternetAccess();
    if (!online) {
      throw NoInternetException('Connected to a network but no internet access.');
    }
  }

  /// Ensures the specified server host is reachable via DNS.
  Future<void> ensureServerReachable(String serverUrl) async {
    try {
      final uri = Uri.parse(serverUrl);
      final host = uri.host.isNotEmpty ? uri.host : serverUrl;
      final res = await InternetAddress.lookup(host).timeout(const Duration(seconds: 3));
      if (res.isEmpty) {
        throw ServerUnreachableException('Unable to reach server host: $host');
      }
    } on Exception {
      throw ServerUnreachableException('Unable to reach server. Please verify the URL and network.');
    }
  }

  /// Set current server URL to be monitored for reachability. Pass null to clear.
  void setCurrentServerUrl(String? serverUrl) {
    _currentServerUrl = serverUrl;
    // Re-probe when server changes
    _probeServer();
  }

  /// Returns last known server reachability state. If no server set, returns true.
  bool get lastKnownServerReachable => _currentServerUrl == null ? true : _lastServerReachable;
}

/// Thrown when the device has no network or no real internet access.
class NoInternetException implements Exception {
  /// Description of the failure.
  final String message;
  NoInternetException(this.message);
  @override
  String toString() => 'NoInternetException: $message';
}

/// Thrown when the Odoo server host cannot be resolved or reached.
class ServerUnreachableException implements Exception {
  /// Description of the failure.
  final String message;
  ServerUnreachableException(this.message);
  @override
  String toString() => 'ServerUnreachableException: $message';
}
