import 'dart:math' as math;
import '../../../core/services/geocoding_service.dart';
import 'package:mobo_feild_service/core/const/map_endpoints.dart';

/// Resolves a customer location into the map tile used by the task card preview.
class LocationMapService {
  /// Returns map tile info for rendering, or null if no location is known.
  /// Stored partner coordinates win; the address is only geocoded when the
  /// partner has none (0,0 = unset in Odoo). Geocoding goes through
  /// [GeocodingService], so the card's pin matches the Map tab's pin, and
  /// an address it can't place in the customer's own country gets no pin.
  ///
  /// [parts], when given, is the address used (a country alone isn't
  /// searched); the one-line [address] is only a fallback for callers
  /// without one.
  static Future<MapTileInfo?> getTileInfo(
    String address, {
    double? lat,
    double? lng,
    AddressParts? parts,
  }) async {
    if (lat != null && lng != null && !(lat == 0 && lng == 0)) {
      return MapTileInfo.fromLatLon(lat, lng, zoom: 15);
    }
    final query = parts ?? AddressParts(street: address);
    final geo = await GeocodingService.instance.locate(query);
    if (geo == null) return null;
    return MapTileInfo.fromLatLon(geo.lat, geo.lng, zoom: 15);
  }
}

/// Slippy-map tile coordinates (OpenStreetMap scheme) for a location.
///
/// Holds the centre tile at [zoom] and the pin's pixel position inside it, so a
/// small grid of tiles can be drawn around the pin.
class MapTileInfo {
  /// Zoom level of the tiles.
  final int zoom;
  /// X index of the tile containing the location.
  final int centerX;
  /// Y index of the tile containing the location.
  final int centerY;
  /// Horizontal pixel offset of the pin within the center tile (256px tiles).
  final double pixelOffsetX;

  /// pixel offset of pin within center tile
  final double pixelOffsetY;

  /// Creates tile info from already computed tile indexes and pin offsets.
  const MapTileInfo({
    required this.zoom,
    required this.centerX,
    required this.centerY,
    required this.pixelOffsetX,
    required this.pixelOffsetY,
  });

  /// Converts a latitude/longitude to tile coordinates using the Web Mercator
  /// projection at [zoom].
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
    return MapEndpoints.tileUrl(zoom, x, y);
  }
}
