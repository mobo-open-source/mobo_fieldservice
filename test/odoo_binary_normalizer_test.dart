import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/utils/odoo_binary_normalizer.dart';

void main() {
  test('flattens Odoo 20 binary objects inside search_read rows', () {
    final rows = <dynamic>[
      {
        'id': 1,
        'image_128': {'content': 'QUJD', 'size': 3},
        'avatar_128': {'content': 'QUJD', 'size': 3, 'filename': 'a.png'},
        'name': 'x',
      },
    ];
    OdooBinaryNormalizer.normalize(rows);
    expect(rows.first['image_128'], 'QUJD');
    expect(rows.first['avatar_128'], 'QUJD');
    expect(rows.first['name'], 'x');
  });

  test('leaves Odoo <= 19 base64 strings, false and other maps untouched', () {
    final row = <String, dynamic>{
      'image_128': 'QUJD',
      'avatar_128': false,
      'driver_id': {'id': 1, 'display_name': 'A'},
      'web_search_read': <String, dynamic>{
        'records': [
          <String, dynamic>{
            'image_1920': {'content': 'WFla', 'size': 3},
          },
        ],
      },
    };
    OdooBinaryNormalizer.normalize(row);
    expect(row['image_128'], 'QUJD');
    expect(row['avatar_128'], false);
    expect(row['driver_id'], {'id': 1, 'display_name': 'A'});
    expect(row['web_search_read']['records'][0]['image_1920'], 'WFla');
  });
}
