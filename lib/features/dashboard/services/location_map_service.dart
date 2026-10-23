import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;

class LocationMapService {
  /// Only definitive answers are cached (a hit, or Nominatim saying "no such
  /// place"). A network error / rate limit is never cached, so the card can
  /// succeed on a later attempt instead of staying "No location" forever.
  static final Map<String, _GeoResult?> _geocodeCache = {};
  static final Map<String, Future<_GeoResult?>> _inFlight = {};

  /// Nominatim allows ~1 request/second; every dashboard card geocodes on
  /// build, so requests are queued one at a time with a gap between them.
  static Future<void> _queueTail = Future.value();
  static const _minGap = Duration(milliseconds: 1100);

  static Future<T> _enqueue<T>(Future<T> Function() job) {
    final result = _queueTail.then((_) => job());
    _queueTail = result
        .then<void>((_) {})
        .catchError((_) {})
        .then((_) => Future<void>.delayed(_minGap));
    return result;
  }

  static Future<_GeoResult?> _geocode(String address) {
    final key = address.trim();
    if (key.isEmpty) return Future.value(null);
    if (_geocodeCache.containsKey(key)) return Future.value(_geocodeCache[key]);
    return _inFlight.putIfAbsent(key, () async {
      try {
        return await _resolve(key);
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  static Future<_GeoResult?> _resolve(String address) async {
    /// Progressive fallback: full → last 2 parts → last part
    final parts = address
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final attempts = <String>{
      address,
      if (parts.length >= 2) parts.skip(parts.length - 2).join(', '),
      if (parts.isNotEmpty) parts.last,
    };

    var definitive = true;
    for (final query in attempts) {
      final r = await _enqueue(() => _nominatimSearch(query));
      if (r.failed) {
        definitive = false;
        continue;
      }
      if (r.geo != null) {
        _geocodeCache[address] = r.geo;
        return r.geo;
      }
    }
    if (definitive) _geocodeCache[address] = null;
    return null;
  }

  static Future<({_GeoResult? geo, bool failed})> _nominatimSearch(
    String query, {
    int retries = 1,
  }) async {
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/search'
        '?q=${Uri.encodeComponent(query)}&format=json&limit=1',
      );
      final resp = await http
          .get(uri, headers: {'User-Agent': 'MoboFieldService/1.0'})
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 429 || resp.statusCode >= 500) {
        if (retries > 0) {
          await Future<void>.delayed(const Duration(seconds: 2));
          return _nominatimSearch(query, retries: retries - 1);
        }
        return (geo: null, failed: true);
      }
      if (resp.statusCode != 200) return (geo: null, failed: true);
      final data = jsonDecode(resp.body);
      if (data is! List || data.isEmpty) return (geo: null, failed: false);
      final lat = double.tryParse(data[0]['lat']?.toString() ?? '');
      final lon = double.tryParse(data[0]['lon']?.toString() ?? '');
      if (lat == null || lon == null) return (geo: null, failed: false);
      return (geo: _GeoResult(lat, lon), failed: false);
    } catch (_) {
      if (retries > 0) {
        await Future<void>.delayed(const Duration(seconds: 2));
        return _nominatimSearch(query, retries: retries - 1);
      }
      return (geo: null, failed: true);
    }
  }

  /// Returns map tile info for rendering, or null if no location is known.
  /// Stored partner coordinates win; the address is only geocoded when the
  /// partner has none (0,0 = unset in Odoo).
  static Future<MapTileInfo?> getTileInfo(
    String address, {
    double? lat,
    double? lng,
  }) async {
    if (lat != null && lng != null && !(lat == 0 && lng == 0)) {
      return MapTileInfo.fromLatLon(lat, lng, zoom: 15);
    }
    final geo = await _geocode(address);
    if (geo == null) return null;
    return MapTileInfo.fromLatLon(geo.lat, geo.lon, zoom: 15);
  }
}

class MapTileInfo {
  final int zoom;
  final int centerX;
  final int centerY;
  final double pixelOffsetX;

  /// pixel offset of pin within center tile
  final double pixelOffsetY;

  const MapTileInfo({
    required this.zoom,
    required this.centerX,
    required this.centerY,
    required this.pixelOffsetX,
    required this.pixelOffsetY,
  });

  factory MapTileInfo.fromLatLon(double lat, double lon, {int zoom = 15}) {
    final n = math.pow(2, zoom).toDouble();
    final xExact = (lon + 180) / 360 * n;
    final latRad = lat * math.pi / 180;
    final yExact =
        (1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
        2 *
        n;

    final tileX = xExact.floor();
    final tileY = yExact.floor();
    final offX = (xExact - tileX) * 256;
    final offY = (yExact - tileY) * 256;

    return MapTileInfo(
      zoom: zoom,
      centerX: tileX,
      centerY: tileY,
      pixelOffsetX: offX,
      pixelOffsetY: offY,
    );
  }

  /// Returns tile URL for relative tile position (dx, dy) from center.
  String tileUrl(int dx, int dy) {
    final maxTile = math.pow(2, zoom).toInt();
    final x = (centerX + dx) % maxTile;
    final y = centerY + dy;
    return 'https://tile.openstreetmap.org/$zoom/$x/$y.png';
  }
}

class _GeoResult {
  final double lat;
  final double lon;
  const _GeoResult(this.lat, this.lon);
}
