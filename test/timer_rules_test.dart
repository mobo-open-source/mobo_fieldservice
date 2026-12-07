import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/const/timer_rules.dart';

void main() {
  test('anything under a minute is saved as one minute', () {
    expect(minimumTimesheet(Duration.zero), const Duration(minutes: 1));
    expect(minimumTimesheet(const Duration(seconds: 1)), const Duration(minutes: 1));
    expect(minimumTimesheet(const Duration(seconds: 59)), const Duration(minutes: 1));
  });

  test('a minute or more is kept exactly as recorded', () {
    expect(minimumTimesheet(const Duration(seconds: 60)), const Duration(seconds: 60));
    expect(minimumTimesheet(const Duration(seconds: 61)), const Duration(seconds: 61));
    expect(minimumTimesheet(const Duration(hours: 2, minutes: 5)), const Duration(hours: 2, minutes: 5));
  });
}
