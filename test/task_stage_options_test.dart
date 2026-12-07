import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/provider/task_provider.dart';

/// The Stage chips of the task filter sheet.
void main() {
  test('"new" and "New" are one chip that filters on both stages', () {
    final options = TaskStageOption.fromRows([
      {'id': 1, 'name': 'new'},
      {'id': 2, 'name': 'New'},
      {'id': 3, 'name': 'Planned'},
      {'id': 4, 'name': 'In Progress'},
      {'id': 5, 'name': 'Done '},
    ]);
    expect(options.map((o) => o.name), ['New', 'Planned', 'In Progress', 'Done']);
    expect(options.first.ids, [1, 2]);
    // The kanban sorts both spellings' columns where the stage belongs.
    expect(options.first.names, ['new', 'New']);
  });

  test('order follows the stages (sequence), nameless rows are skipped', () {
    final options = TaskStageOption.fromRows([
      {'id': 9, 'name': 'Planned'},
      {'id': 8, 'name': ''},
      {'id': 7, 'name': 'new'},
    ]);
    expect(options.map((o) => o.name), ['Planned', 'new']);
  });
}
