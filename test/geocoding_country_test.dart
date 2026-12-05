import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/company_country_service.dart';
import 'package:mobo_feild_service/core/services/geocoding_service.dart';
import 'package:mobo_feild_service/features/dashboard/model/dashboard_task_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A Nominatim jsonv2 result with `addressdetails=1`.
Map<String, dynamic> _place(
  String lat,
  String lon, {
  int rank = 21,
  String? country,
}) => {
  'lat': lat,
  'lon': lon,
  'place_rank': rank,
  if (country != null) 'address': {'country_code': country},
};

void main() {
  group('country code', () {
    test('is normalised to a lower-case two-letter code', () {
      expect(AddressParts.normalizeCountryCode('IN'), 'in');
      expect(AddressParts.normalizeCountryCode(' in '), 'in');
      // Odoo sends false for an empty field.
      expect(AddressParts.normalizeCountryCode(false), '');
      expect(AddressParts.normalizeCountryCode(null), '');
      expect(AddressParts.normalizeCountryCode('IND'), '');
      expect(AddressParts.normalizeCountryCode(''), '');
    });

    test('is part of the cache key', () {
      const india = AddressParts(zip: '673016', countryCode: 'IN');
      const russia = AddressParts(zip: '673016', countryCode: 'RU');
      const none = AddressParts(zip: '673016');
      expect(india.key, isNot(russia.key));
      expect(india.key, isNot(none.key));
      expect(india.key, const AddressParts(zip: '673016', countryCode: 'in').key);
      expect(india.key, endsWith('|in'));
      expect(none.withCountryCode('IN').key, india.key);
    });

    test('a country without its code still counts as a country', () {
      expect(const AddressParts(zip: '1').hasNoCountry, isTrue);
      expect(const AddressParts(zip: '1', country: 'India').hasNoCountry, isFalse);
      expect(const AddressParts(zip: '1', countryCode: 'IN').hasNoCountry, isFalse);
    });

    test('the device cache key was bumped so wrong pins are dropped', () {
      expect(GeocodingService.cacheKey, 'geocode_cache_v2');
    });
  });

  group('attemptsFor', () {
    test('every attempt is restricted to the customer country', () {
      const a = AddressParts(
        street: 'Mavoor Road',
        city: 'Kozhikode',
        zip: '673016',
        state: 'Kerala',
        country: 'India',
        countryCode: 'IN',
      );
      final attempts = GeocodingService.attemptsFor(a);
      expect(attempts, hasLength(3));
      for (final attempt in attempts) {
        expect(attempt.params['countrycodes'], 'in');
      }

      // 1) structured, with the street.
      expect(attempts[0].params, {
        'street': 'Mavoor Road',
        'city': 'Kozhikode',
        'state': 'Kerala',
        'postalcode': '673016',
        'country': 'India',
        'countrycodes': 'in',
      });
      expect(attempts[0].areaOnly, isFalse);

      // 2) structured, without the street: approximate.
      expect(attempts[1].params.containsKey('street'), isFalse);
      expect(attempts[1].params['postalcode'], '673016');
      expect(attempts[1].areaOnly, isTrue);

      // 3) free text.
      expect(attempts[2].params, {
        'q': 'Mavoor Road, Kozhikode, Kerala, 673016, India',
        'countrycodes': 'in',
      });
    });

    test('the QA case: a postcode alone is searched only within the country', () {
      const a = AddressParts(zip: '673016', country: 'India', countryCode: 'IN');
      final attempts = GeocodingService.attemptsFor(a);
      expect(attempts, hasLength(2));
      expect(attempts[0].params, {
        'postalcode': '673016',
        'country': 'India',
        'countrycodes': 'in',
      });
      expect(attempts[0].areaOnly, isTrue);
      expect(attempts[1].params, {'q': '673016, India', 'countrycodes': 'in'});
    });

    test('with no country, a postcode alone is never searched', () {
      expect(GeocodingService.attemptsFor(const AddressParts(zip: '673016')), isEmpty);
      expect(
        GeocodingService.attemptsFor(
          const AddressParts(zip: '673016', state: 'Kerala'),
        ),
        isEmpty,
      );
    });

    test('with no country, a street or town is still searched (unrestricted)', () {
      final attempts = GeocodingService.attemptsFor(
        const AddressParts(city: 'Kozhikode', zip: '673016'),
      );
      expect(attempts, hasLength(2));
      for (final attempt in attempts) {
        expect(attempt.params.containsKey('countrycodes'), isFalse);
      }
      expect(attempts[0].params['city'], 'Kozhikode');
      expect(attempts[1].params['q'], 'Kozhikode, 673016');
    });

    test('an invalid country code is not sent', () {
      final attempts = GeocodingService.attemptsFor(
        const AddressParts(city: 'Kozhikode', countryCode: 'false'),
      );
      for (final attempt in attempts) {
        expect(attempt.params.containsKey('countrycodes'), isFalse);
      }
    });

    test('the request asks for address details so the country can be checked', () {
      final params = GeocodingService.requestParams(
        const GeoAttempt({'postalcode': '673016', 'countrycodes': 'in'}),
      );
      expect(params, {
        'postalcode': '673016',
        'countrycodes': 'in',
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '3',
      });
    });
  });

  group('pickResult', () {
    test('drops a result from another country', () {
      final data = [
        _place('51.0', '115.0', country: 'ru'), // Катаево, Zabaykalsky Krai
        _place('11.2534', '75.8096', country: 'in'), // Kozhikode
      ];
      final p = GeocodingService.pickResult(data, countryCode: 'IN');
      expect(p, isNotNull);
      expect(p!.lat, 11.2534);
      expect(p.lng, 75.8096);
      expect(p.precision, GeoPrecision.area);
    });

    test('gives nothing when every result is in another country', () {
      final data = [_place('51.0', '115.0', country: 'ru')];
      expect(GeocodingService.pickResult(data, countryCode: 'in'), isNull);
    });

    test('drops a result whose country can\'t be told', () {
      final data = [_place('51.0', '115.0')];
      expect(GeocodingService.pickResult(data, countryCode: 'in'), isNull);
    });

    test('without an expected country, takes the first usable result', () {
      final data = [_place('51.0', '115.0', country: 'ru')];
      expect(GeocodingService.pickResult(data)?.lat, 51.0);
    });

    test('still rejects state/country centres and prefers an exact match', () {
      final data = [
        _place('10.0', '76.0', rank: 8, country: 'in'), // state
        _place('11.0', '75.0', rank: 21, country: 'in'), // postcode area
        _place('11.2', '75.8', rank: 30, country: 'in'), // building
      ];
      final p = GeocodingService.pickResult(data, countryCode: 'in');
      expect(p!.lat, 11.2);
      expect(p.precision, GeoPrecision.exact);

      expect(
        GeocodingService.pickResult([data.first], countryCode: 'in'),
        isNull,
      );
    });

    test('anything but a list is no result', () {
      expect(GeocodingService.pickResult({'error': 'x'}), isNull);
      expect(GeocodingService.pickResult(null), isNull);
    });
  });

  group('company country fallback', () {
    test('reads the code from a res.company row', () {
      expect(
        CompanyCountryService.codeFrom([
          {'id': 1, 'country_code': 'IN'},
        ]),
        'in',
      );
      expect(
        CompanyCountryService.codeFrom([
          {'id': 1, 'country_code': false},
        ]),
        '',
      );
      expect(CompanyCountryService.codeFrom([]), '');
      expect(CompanyCountryService.codeFrom(null), isNull);
    });
  });

  group('locate', () {
    final geo = GeocodingService.instance;
    late Future<String?> Function() original;

    setUp(() {
      original = geo.fallbackCountryCode;
      geo.debugForgetMemory();
    });

    tearDown(() {
      geo.fallbackCountryCode = original;
      geo.debugForgetMemory();
    });

    test('a customer without a country is searched in the company country',
        () async {
      const address = AddressParts(city: 'Kozhikode', zip: '673016');
      final companyKey = address.withCountryCode('in').key;
      SharedPreferences.setMockInitialValues({
        GeocodingService.cacheKey: jsonEncode({
          companyKey: {
            'lat': 11.2534,
            'lng': 75.8096,
            'p': 'area',
            't': DateTime.now().millisecondsSinceEpoch,
          },
        }),
      });
      geo.fallbackCountryCode = () async => 'IN';

      final p = await geo.locate(address);
      expect(p?.lat, 11.2534);
      expect(p?.lng, 75.8096);
    });

    test('the customer\'s own country wins over the company\'s', () async {
      const address = AddressParts(zip: '673016', countryCode: 'IN');
      SharedPreferences.setMockInitialValues({
        GeocodingService.cacheKey: jsonEncode({
          address.key: {
            'lat': 11.2534,
            'lng': 75.8096,
            'p': 'area',
            't': DateTime.now().millisecondsSinceEpoch,
          },
        }),
      });
      var asked = false;
      geo.fallbackCountryCode = () async {
        asked = true;
        return 'ru';
      };
      final p = await geo.locate(address);
      expect(asked, isFalse);
      expect(p?.lat, 11.2534);
    });

    test('no country anywhere: a postcode alone gives no pin, no request',
        () async {
      SharedPreferences.setMockInitialValues({});
      geo.fallbackCountryCode = () async => '';
      expect(await geo.locate(const AddressParts(zip: '673016')), isNull);
    });

    test('a company country that couldn\'t be read is not remembered',
        () async {
      SharedPreferences.setMockInitialValues({});
      geo.fallbackCountryCode = () async => null;
      expect(await geo.locate(const AddressParts(zip: '673016')), isNull);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(GeocodingService.cacheKey);
      final cached = raw == null ? const {} : jsonDecode(raw) as Map;
      expect(cached.containsKey(const AddressParts(zip: '673016').key), isFalse);
    });

    test('the old cache is dropped from the device', () async {
      SharedPreferences.setMockInitialValues({
        'geocode_cache_v1': jsonEncode({
          '||673016||india': {'lat': 51.0, 'lng': 115.0, 'p': 'area', 't': 0},
        }),
      });
      geo.fallbackCountryCode = () async => '';
      await geo.locate(const AddressParts(zip: '673016'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('geocode_cache_v1'), isFalse);
    });
  });

  test('a dashboard task carries its customer country code', () {
    final t = DashboardTask.fromMap({
      'id': 1,
      'name': 'Fix',
      'partner_id': [3, 'Acme Corporation'],
      'partner_city': 'Kozhikode',
      'partner_zip': '673016',
      'partner_country': 'India',
      'partner_country_code': 'IN',
    });
    expect(t.addressParts.countryCode, 'IN');
    expect(t.addressParts.isoCountryCode, 'in');

    final none = DashboardTask.fromMap({
      'id': 2,
      'name': 'Fix',
      'partner_zip': '673016',
      'partner_country_code': false,
    });
    expect(none.addressParts.countryCode, '');
  });
}
