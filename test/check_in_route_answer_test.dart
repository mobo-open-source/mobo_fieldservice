import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/services/check_in_service.dart';

void main() {
  group('CheckInService.answersForEmployee', () {
    test('a missing answer (route not on this server) never counts', () {
      expect(CheckInService.answersForEmployee(null, 7), isFalse);
      expect(CheckInService.answersForEmployee(null, null), isFalse);
    });

    test('the answer counts when it is about the employee we mean to act as',
        () {
      expect(
        CheckInService.answersForEmployee({'id': 7, 'attendance_state': 'x'}, 7),
        isTrue,
      );
    });

    test(
        'an older server answering for its default company (no employee, or '
        'a different one) is not taken as the truth about our employee', () {
      expect(CheckInService.answersForEmployee(<String, dynamic>{}, 7), isFalse);
      expect(CheckInService.answersForEmployee({'id': 3}, 7), isFalse);
    });

    test('with no particular employee in mind the server answer stands', () {
      expect(CheckInService.answersForEmployee(<String, dynamic>{}, null), isTrue);
      expect(CheckInService.answersForEmployee({'id': 3}, null), isTrue);
    });
  });
}
