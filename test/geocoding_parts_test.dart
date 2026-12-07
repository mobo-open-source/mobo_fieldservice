import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/geocoding_service.dart';
import 'package:mobo_feild_service/features/dashboard/model/dashboard_task_model.dart';

void main() {
  test('address parts build a stable key and a one-line fallback', () {
    const a = AddressParts(
      street: ' 77 Santa Barbara Rd ',
      city: 'Pleasant Hill',
      zip: '94523',
      state: 'California',
      country: 'United States',
      countryCode: 'US',
    );
    expect(a.isEmpty, isFalse);
    expect(
      a.key,
      '77 santa barbara rd|pleasant hill|94523|california|united states|us',
    );
    expect(
      a.oneLine,
      '77 Santa Barbara Rd, Pleasant Hill, California, 94523, United States',
    );
  });

  test('a country alone is not an address', () {
    expect(const AddressParts(country: 'United States').isEmpty, isTrue);
    expect(const AddressParts().isEmpty, isTrue);
  });

  test('a dashboard task keeps its address split into parts', () {
    final t = DashboardTask.fromMap({
      'id': 1,
      'name': 'Fix',
      'partner_id': [3, 'Acme'],
      'partner_street': '77 Santa Barbara Rd',
      'partner_city': 'Pleasant Hill',
      'partner_zip': '94523',
      'partner_state': 'California',
      'partner_country': 'United States',
    });
    expect(t.addressParts.zip, '94523');
    expect(t.addressParts.state, 'California');
    // The display address is unchanged (street, city, country).
    expect(t.partnerAddress, '77 Santa Barbara Rd, Pleasant Hill, United States');
    expect(t.locationApproximate, isFalse);
  });

  test('withCoords can mark a task as approximately located', () {
    final t = DashboardTask.fromMap({'id': 1, 'name': 'Fix'});
    final placed = t.withCoords(37.9, -122.0, approximate: true);
    expect(placed.partnerLat, 37.9);
    expect(placed.locationApproximate, isTrue);
    expect(placed.addressParts.key, t.addressParts.key);
  });
}
