import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/own_employee_resolver.dart';

void main() {
  const chicago = OwnEmployee(id: 10, companyId: 2, companyName: 'Chicago');
  const sanFrancisco =
      OwnEmployee(id: 20, companyId: 1, companyName: 'San Francisco');

  group('OwnEmployeeResolver.pick', () {
    test('returns null when there are no employees', () {
      expect(OwnEmployeeResolver.pick(const [], [1, 2]), isNull);
    });

    test('prefers the employee of the first preferred company that has one', () {
      final employees = [chicago, sanFrancisco];
      expect(OwnEmployeeResolver.pick(employees, [1, 2]), sanFrancisco);
      expect(OwnEmployeeResolver.pick(employees, [2, 1]), chicago);
    });

    test('uses an employee in a non-active company when that is all there is',
        () {
      // Active company is San Francisco (1) but the only employee is in
      // Chicago (2): that employee is still the one to act as.
      expect(OwnEmployeeResolver.pick([chicago], [1]), chicago);
    });

    test('ignores null preferences and falls back to the first employee', () {
      expect(OwnEmployeeResolver.pick([chicago, sanFrancisco], [null, 9]),
          chicago);
    });
  });
}
