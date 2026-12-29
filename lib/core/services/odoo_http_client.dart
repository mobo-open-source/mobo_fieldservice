import 'package:http/http.dart' as http;

import 'device_user_agent.dart';

/// The [http.BaseClient] for requests to the Odoo server: it sends
/// [DeviceUserAgent.value] as `User-Agent`, so Odoo's Devices list shows this
/// phone as "Android Mozilla" / "Iphone Mozilla" rather than "Unknown
/// Unknown" (Dart's default `Dart/3.x (dart:io)`), and as one device.
///
/// Pass it as `httpClient:` to every `OdooClient`; `odoo_rpc` otherwise uses
/// a bare `http.Client()`. Only for the Odoo server: other hosts keep their
/// own user agent. [headers], if given, go on every request too.
class OdooHttpClient extends http.BaseClient {
  OdooHttpClient([http.Client? inner, this.headers = const {}])
    : _inner = inner ?? http.Client();

  final http.Client _inner;
  final Map<String, String> headers;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['User-Agent'] = DeviceUserAgent.value;
    request.headers.addAll(headers);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// Drops the cookies of answers that are not Odoo's JSON, for the client
/// `odoo_rpc` sends its calls through.
///
/// `odoo_rpc` takes any `session_id` cookie for the user's new session. A
/// proxy's error page or a Wi-Fi login page can set one of its own, and the
/// app would then lose the real one.
class JsonCookiesClient extends http.BaseClient {
  JsonCookiesClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    final headers = response.headers;
    if (headers.containsKey('set-cookie') &&
        !(headers['content-type'] ?? '').contains('json')) {
      headers.remove('set-cookie');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
