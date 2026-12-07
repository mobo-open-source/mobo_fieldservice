/// Third-party map services the app talks to: map tiles, address search
/// (Nominatim) and driving routes (OSRM).
///
/// The defaults are the free public OpenStreetMap services. Their usage
/// policies allow light use only and ask heavy users to run their own
/// server or use a commercial provider:
///
/// * tiles: https://operations.osmfoundation.org/policies/tiles/
/// * Nominatim: https://operations.osmfoundation.org/policies/nominatim/
/// * `router.project-osrm.org` is a demo server, not meant for production.
///
/// A deployment with many users should point these at its own or a paid
/// service at build time, e.g.:
///
/// ```sh
/// flutter build appbundle \
///   --dart-define=MAP_TILE_URL=https://tiles.example.com/{z}/{x}/{y}.png \
///   --dart-define=NOMINATIM_URL=https://nominatim.example.com \
///   --dart-define=ROUTING_URLS=https://osrm.example.com/route/v1/driving
/// ```
class MapEndpoints {
  MapEndpoints._();

  /// Map tile URL template with `{z}`, `{x}` and `{y}` placeholders.
  static const tileUrlTemplate = String.fromEnvironment(
    'MAP_TILE_URL',
    defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  );

  /// Base URL of the Nominatim server used for address search and reverse
  /// geocoding (no trailing slash).
  static const nominatimBaseUrl = String.fromEnvironment(
    'NOMINATIM_URL',
    defaultValue: 'https://nominatim.openstreetmap.org',
  );

  /// Comma-separated OSRM `route/v1/driving` endpoints, tried in order.
  static const _routingUrls = String.fromEnvironment(
    'ROUTING_URLS',
    defaultValue:
        'https://router.project-osrm.org/route/v1/driving,'
        'https://routing.openstreetmap.de/routed-car/route/v1/driving',
  );

  /// The routing endpoints from [_routingUrls], in the order they are tried.
  static List<String> get routingServers => [
    for (final url in _routingUrls.split(','))
      if (url.trim().isNotEmpty) url.trim(),
  ];

  /// Returns the tile URL for one tile, filling in [tileUrlTemplate].
  static String tileUrl(int z, int x, int y) => tileUrlTemplate
      .replaceAll('{z}', '$z')
      .replaceAll('{x}', '$x')
      .replaceAll('{y}', '$y');
}
