import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';

/// The Task and Shift lists show what was created last first.
void main() {
  test('the Task list sorts by creation (id), newest first', () {
    expect(TaskService.listOrder, 'id desc');
  });

  test('the Shift list sorts by creation (id), newest first', () {
    expect(ShiftService.newestFirst, 'id desc');
  });

  test("the Start Timer list keeps Odoo's own shift order (by start date)", () {
    expect(ShiftService.order, 'start_datetime desc, id desc');
    expect(ShiftService.order, isNot(ShiftService.newestFirst));
  });
}
