import 'package:http/http.dart' as http;

import 'device_user_agent.dart';

/// The [http.BaseClient] for requests to the Odoo server: it sends
/// [DeviceUserAgent.value] as `User-Agent`, so Odoo's Devices list shows this
/// phone as "Android Mozilla" / "Iphone Mozilla" rather than "Unknown
/// Unknown" (Dart's default `Dart/3.x (dart:io)`), and as one device.
///
/// Pass it as `httpClient:` to every `OdooClient`; `odoo_rpc` otherwise uses
/// a bare `http.Client()`. Only for the Odoo server: other hosts keep their
/// own user agent.
class OdooHttpClient extends http.BaseClient {
  OdooHttpClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['User-Agent'] = DeviceUserAgent.value;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
