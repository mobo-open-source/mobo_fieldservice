import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'company_country_service.dart';
import 'package:mobo_feild_service/core/const/map_endpoints.dart';

/// How trustworthy a geocoded position is.
enum GeoPrecision {
  /// A building, house or street was matched.
  exact,

  /// Only the town / district / postcode was matched: the pin is in the
  /// right area but not at the door.
  area,
}

/// A geocoded position together with how precisely it was matched.
class GeoPoint {
  /// Latitude in degrees.
  final double lat;
  /// Longitude in degrees.
  final double lng;
  /// Whether the point is at the address or only in its area.
  final GeoPrecision precision;
  const GeoPoint(this.lat, this.lng, this.precision);
}

/// The parts of a postal address, kept separate so the geocoder can search
/// street / town / postcode / country properly instead of guessing from one
/// comma-joined string.
class AddressParts {
  /// Street line of the address.
  final String street;
  /// Town or city.
  final String city;
  /// Postal code.
  final String zip;
  /// State or province name.
  final String state;

  /// The country's name (`country_id` display name), sent as the structured
  /// search's `country`.
  final String country;

  /// The country's ISO 3166-1 alpha-2 code (`res.partner.country_code`,
  /// e.g. "IN"). Every search is restricted to it and every answer must be
  /// in it: a postcode alone is ambiguous across countries (673016 is both
  /// Kozhikode, India and a village in Russia).
  final String countryCode;

  const AddressParts({
    this.street = '',
    this.city = '',
    this.zip = '',
    this.state = '',
    this.country = '',
    this.countryCode = '',
  });

  /// [raw] as a lower-case two-letter code (what Nominatim's `countrycodes`
  /// and `address.country_code` use), or '' when it isn't one -- Odoo sends
  /// `false` for an empty field.
  static String normalizeCountryCode(Object? raw) {
    if (raw is! String) return '';
    final code = raw.trim().toLowerCase();
    return RegExp(r'^[a-z]{2}$').hasMatch(code) ? code : '';
  }

  /// [countryCode], normalised (see [normalizeCountryCode]).
  String get isoCountryCode => normalizeCountryCode(countryCode);

  /// True when the address names no country at all (neither a name nor a
  /// code), so the company's country may stand in for it.
  bool get hasNoCountry =>
      country.trim().isEmpty && isoCountryCode.isEmpty;

  /// True when the address has no street, city, postcode or state, so there is nothing to search.
  bool get isEmpty =>
      street.trim().isEmpty &&
      city.trim().isEmpty &&
      zip.trim().isEmpty &&
      state.trim().isEmpty;

  /// Stable cache key. Includes the country code, so the same street and
  /// postcode in two countries are never mixed up.
  String get key => [street, city, zip, state, country, isoCountryCode]
      .map((s) => s.trim().toLowerCase())
      .join('|');

  /// One-line version, for the free-text fallback.
  String get oneLine => [street, city, state, zip, country]
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join(', ');

  /// Returns a copy of this address with its [countryCode] replaced by [code].
  AddressParts withCountryCode(String code) => AddressParts(
    street: street,
    city: city,
    zip: zip,
    state: state,
    country: country,
    countryCode: code,
  );
}

/// One Nominatim `/search` request the geocoder may make for an address.
@immutable
class GeoAttempt {
  /// The address part of the query (structured fields or `q`), including
  /// `countrycodes` when the country is known.
  final Map<String, String> params;

  /// The query has no street, so whatever it finds only places the area
  /// (see [GeoPrecision.area]).
  final bool areaOnly;

  const GeoAttempt(this.params, {this.areaOnly = false});
}

/// Turns a customer's address into map coordinates.
///
/// Compared with the single free-text lookup it replaces:
///  * searches the address by its parts (street, town, postcode, state,
///    country), which Nominatim resolves far more precisely;
///  * restricts every search to the customer's country (or, when the
///    customer has none, the company's) and drops any answer from another
///    country -- a postcode alone is ambiguous across countries;
///  * grades every answer by its place rank, and never settles for a state
///    or country centre -- a visit is either placed at the address, placed
///    in the right town and marked as approximate, or not placed at all;
///  * remembers results on the device, so pins don't move between launches
///    and the public server isn't asked the same thing again;
///  * keeps to Nominatim's one-request-per-second rule.
class GeocodingService {
  GeocodingService._();
  /// Shared singleton instance.
  static final GeocodingService instance = GeocodingService._();

  /// How long a successful lookup stays in the device cache.
  static const _hitTtl = Duration(days: 90);
  /// How long a failed lookup (nothing found) is remembered before it is tried again.
  static const _missTtl = Duration(days: 3);
  /// Minimum pause between requests, to respect Nominatim's one-request-per-second rule.
  static const _minGap = Duration(milliseconds: 1100);

  /// v2: keys carry the country code, and v1 could hold pins in the wrong
  /// country (an unrestricted postcode-only search), so it is dropped.
  @visibleForTesting
  static const cacheKey = 'geocode_cache_v2';
  /// Older cache keys that are deleted whenever the cache is loaded or cleared.
  static const _legacyCacheKeys = ['geocode_cache_v1'];
  /// User-Agent header sent to Nominatim, which requires clients to identify themselves.
  static const _userAgent = 'MoboFieldService/1.0 (com.cybrosys.mobo_feild_service)';

  /// place_rank: 26+ = road / building, 16-25 = town / suburb / postcode,
  /// below 16 = county / state / country (rejected).
  static const _exactRank = 26;
  static const _areaRank = 16;

  /// The country to search in when the customer has none: the selected
  /// company's (see [CompanyCountryService]). Null = couldn't be read right
  /// now, '' = the company has none either. Replaceable in tests.
  @visibleForTesting
  Future<String?> Function() fallbackCountryCode = CompanyCountryService.code;

  /// In-memory copy of the device cache, keyed by [AddressParts.key]; null until loaded.
  Map<String, dynamic>? _cache;
  /// Lookups currently running, so concurrent requests for one address share a single search.
  final Map<String, Future<GeoPoint?>> _inFlight = {};
  /// Tail of the request queue; each network search waits for it so requests are spaced out.
  Future<void> _queueTail = Future.value();

  /// Loads the device cache from storage on first use, removing legacy cache keys.
  ///
  /// Falls back to an empty cache when nothing is stored or it cannot be read.
  Future<Map<String, dynamic>> _loadCache() async {
    final known = _cache;
    if (known != null) return known;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final old in _legacyCacheKeys) {
        if (prefs.containsKey(old)) await prefs.remove(old);
      }
      final raw = prefs.getString(cacheKey);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return _cache = decoded;
      }
    } catch (_) {}
    return _cache = <String, dynamic>{};
  }

  /// Writes the in-memory cache to storage, ignoring failures.
  Future<void> _saveCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cacheKey, jsonEncode(_cache ?? {}));
    } catch (_) {}
  }

  /// Tests only: forget the in-memory copy of the device cache, so the next
  /// lookup reads it from storage again.
  @visibleForTesting
  void debugForgetMemory() => _cache = null;

  /// Drops everything remembered (e.g. on logout).
  Future<void> clear() async {
    _cache = <String, dynamic>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(cacheKey);
      for (final old in _legacyCacheKeys) {
        await prefs.remove(old);
      }
    } catch (_) {}
  }

  /// Runs [job] after all earlier queued jobs and holds back the next one by [_minGap].
  Future<T> _enqueue<T>(Future<T> Function() job) {
    final result = _queueTail.then((_) => job());
    _queueTail = result
        .then<void>((_) {})
        .catchError((_) {})
        .then((_) => Future<void>.delayed(_minGap));
    return result;
  }

  /// The position for [address], or null when it can't be placed reliably.
  Future<GeoPoint?> locate(AddressParts address) async {
    if (address.isEmpty) return null;

    // No country on the customer: search in the company's.
    var query = address;
    var countryKnown = true;
    if (address.hasNoCountry) {
      String? fallback;
      try {
        fallback = await fallbackCountryCode();
      } catch (_) {}
      countryKnown = fallback != null;
      final code = AddressParts.normalizeCountryCode(fallback);
      if (code.isNotEmpty) query = address.withCountryCode(code);
    }

    final key = query.key;
    return _inFlight.putIfAbsent(key, () async {
      try {
        final cache = await _loadCache();
        final cached = _fromCache(cache[key]);
        if (cached.known) return cached.point;

        final result = await _resolve(query);
        // A result found without knowing whether the company has a country
        // (it couldn't be read) isn't remembered: next time may search in
        // the right one.
        if (result.definitive && countryKnown) {
          cache[key] = result.point == null
              ? {'n': 1, 't': DateTime.now().millisecondsSinceEpoch}
              : {
                  'lat': result.point!.lat,
                  'lng': result.point!.lng,
                  'p': result.point!.precision.name,
                  't': DateTime.now().millisecondsSinceEpoch,
                };
          await _saveCache();
        }
        return result.point;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  /// Reads a cache [entry]. `known` is false when it is missing, malformed or expired; otherwise
  /// `point` is the cached position, or null for a remembered "not found".
  ({bool known, GeoPoint? point}) _fromCache(dynamic entry) {
    if (entry is! Map) return (known: false, point: null);
    final t = (entry['t'] as num?)?.toInt() ?? 0;
    final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(t));
    if (entry['n'] == 1) {
      return age < _missTtl ? (known: true, point: null) : (known: false, point: null);
    }
    final lat = (entry['lat'] as num?)?.toDouble();
    final lng = (entry['lng'] as num?)?.toDouble();
    if (lat == null || lng == null || age > _hitTtl) {
      return (known: false, point: null);
    }
    final precision = entry['p'] == 'exact' ? GeoPrecision.exact : GeoPrecision.area;
    return (known: true, point: GeoPoint(lat, lng, precision));
  }

  /// The searches tried for [a], most precise first:
  ///  1. the whole address, searched by its parts;
  ///  2. without the street -- the right town / postcode, marked
  ///     approximate;
  ///  3. free text, for addresses the structured search can't parse.
  ///
  /// Every one carries `countrycodes` when the country is known. Without a
  /// country nothing is searched on a postcode alone (it exists in many
  /// countries): a town or street is required.
  static List<GeoAttempt> attemptsFor(AddressParts a) {
    final street = a.street.trim();
    final city = a.city.trim();
    final state = a.state.trim();
    final zip = a.zip.trim();
    final country = a.country.trim();
    final code = a.isoCountryCode;
    final restricted = code.isNotEmpty;

    final where = <String, String>{
      if (city.isNotEmpty) 'city': city,
      if (state.isNotEmpty) 'state': state,
      if (zip.isNotEmpty) 'postalcode': zip,
      if (country.isNotEmpty) 'country': country,
      if (restricted) 'countrycodes': code,
    };

    final oneLine = a.oneLine;
    return [
      if (street.isNotEmpty) GeoAttempt({'street': street, ...where}),
      if (restricted ? (city.isNotEmpty || zip.isNotEmpty) : city.isNotEmpty)
        GeoAttempt(where, areaOnly: true),
      if (oneLine.isNotEmpty &&
          (restricted || street.isNotEmpty || city.isNotEmpty))
        GeoAttempt({'q': oneLine, if (restricted) 'countrycodes': code}),
    ];
  }

  /// The full query string of [attempt]: `addressdetails` is asked for so
  /// each answer's country can be checked (see [pickResult]).
  static Map<String, String> requestParams(GeoAttempt attempt) => {
    ...attempt.params,
    'format': 'jsonv2',
    'addressdetails': '1',
    'limit': '3',
  };

  /// The best usable place in a Nominatim `/search` answer [data], or null.
  ///
  /// Places below town level (county / state / country) are skipped, and
  /// so is any place outside [countryCode] when one is given -- including
  /// one whose country can't be told. An exact (street / building) match is
  /// preferred over the first area-level one.
  static GeoPoint? pickResult(dynamic data, {String countryCode = ''}) {
    if (data is! List) return null;
    final expected = AddressParts.normalizeCountryCode(countryCode);
    GeoPoint? best;
    for (final r in data.whereType<Map>()) {
      final lat = double.tryParse(r['lat']?.toString() ?? '');
      final lng = double.tryParse(r['lon']?.toString() ?? '');
      final rawRank = r['place_rank'];
      final rank = rawRank is num
          ? rawRank.toInt()
          : int.tryParse(rawRank?.toString() ?? '') ?? 0;
      if (lat == null || lng == null || rank < _areaRank) continue;
      if (expected.isNotEmpty) {
        final address = r['address'];
        final found = address is Map
            ? AddressParts.normalizeCountryCode(address['country_code'])
            : '';
        if (found != expected) continue;
      }
      final point = GeoPoint(
        lat,
        lng,
        rank >= _exactRank ? GeoPrecision.exact : GeoPrecision.area,
      );
      if (point.precision == GeoPrecision.exact) return point;
      best ??= point;
    }
    return best;
  }

  /// Tries each search from [attemptsFor] in order and returns the first position found.
  ///
  /// `definitive` is false when no position was found and a request failed, so the miss must
  /// not be cached.
  Future<({GeoPoint? point, bool definitive})> _resolve(AddressParts a) async {
    var definitive = true;
    final code = a.isoCountryCode;
    for (final attempt in attemptsFor(a)) {
      final r = await _enqueue(() => _search(attempt, code));
      if (r.failed) definitive = false;
      final p = r.point;
      if (p != null) {
        return (
          point: attempt.areaOnly ? GeoPoint(p.lat, p.lng, GeoPrecision.area) : p,
          definitive: true,
        );
      }
    }
    return (point: null, definitive: definitive);
  }

  /// Runs one Nominatim search for [attempt], keeping only places in [countryCode].
  ///
  /// Retries once after two seconds on a timeout, a rate-limit (429) or a server error; `failed`
  /// is true when no usable answer could be obtained.
  Future<({GeoPoint? point, bool failed})> _search(
    GeoAttempt attempt,
    String countryCode, {
    int retries = 1,
  }) async {
    try {
      final uri = Uri.parse(
        '${MapEndpoints.nominatimBaseUrl}/search',
      ).replace(queryParameters: requestParams(attempt));
      final resp = await http
          .get(uri, headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 429 || resp.statusCode >= 500) {
        if (retries > 0) {
          await Future<void>.delayed(const Duration(seconds: 2));
          return _search(attempt, countryCode, retries: retries - 1);
        }
        return (point: null, failed: true);
      }
      if (resp.statusCode != 200) return (point: null, failed: true);
      final data = jsonDecode(resp.body);
      return (
        point: pickResult(data, countryCode: countryCode),
        failed: false,
      );
    } catch (_) {
      if (retries > 0) {
        await Future<void>.delayed(const Duration(seconds: 2));
        return _search(attempt, countryCode, retries: retries - 1);
      }
      return (point: null, failed: true);
    }
  }
}
