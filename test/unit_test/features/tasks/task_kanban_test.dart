/// How the Task kanban board cuts tasks into columns. The default cut is
/// Odoo's own Field Service board: one column per planned start day, with a
/// leading "None" column for unscheduled tasks.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/task_filter.dart';
import 'package:mobo_feild_service/features/tasks/model/task_kanban.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';

TaskModel task(
  int id, {
  DateTime? start,
  String name = 'Task',
  String stage = 'New',
  int priority = 0,
  int sequence = 0,
  String tags = '',
  String assignee = '',
  String project = 'Field Service',
  List<int> ids = const [],
}) => TaskModel(
  id: id,
  name: '$name $id',
  projectName: project,
  stageName: stage,
  assigneeName: assignee,
  createDate: '2026-01-01',
  partnerName: 'Client',
  partnerStreet: '',
  partnerCity: '',
  partnerCountry: '',
  partnerPhone: '',
  scheduledStart: '',
  scheduledEnd: '',
  deadline: '',
  priority: priority,
  description: '',
  allocatedHours: 0,
  effectiveHours: 0,
  remainingHours: 0,
  tagNames: tags,
  underWarranty: false,
  sequence: sequence,
  plannedDateBegin: start,
  assigneeIds: ids,
);

void main() {
  group('buildDateColumns -- the backend default', () {
    test('matches the Odoo board: None first, then each day ascending',
        () {
      // The screenshot: 3 unscheduled, 1 on 06 Nov, 2 on 20 Nov.
      final cols = buildDateColumns([
        task(1, start: DateTime(2026, 11, 20, 16)),
        task(2),
        task(3, start: DateTime(2026, 11, 6, 16, 5)),
        task(4),
        task(5, start: DateTime(2026, 11, 20, 16)),
        task(6),
      ]);

      expect(cols.map((c) => c.label), ['None', '06 Nov 2026', '20 Nov 2026']);
      expect(cols.map((c) => c.tasks.length), [3, 1, 2]);
    });

    test('puts tasks that share a day into one column, at any hour', () {
      final cols = buildDateColumns([
        task(1, start: DateTime(2026, 11, 20, 0, 5)),
        task(2, start: DateTime(2026, 11, 20, 23, 55)),
      ]);
      expect(cols, hasLength(1));
      expect(cols.single.tasks, hasLength(2));
    });

    test('splits at local midnight', () {
      final cols = buildDateColumns([
        task(1, start: DateTime(2026, 11, 20, 23, 59)),
        task(2, start: DateTime(2026, 11, 21, 0, 1)),
      ]);
      expect(cols.map((c) => c.label), ['20 Nov 2026', '21 Nov 2026']);
    });

    test('sorts days chronologically across months and years, not as text',
        () {
      final cols = buildDateColumns([
        task(1, start: DateTime(2027, 1, 2)),
        task(2, start: DateTime(2026, 12, 30)),
        task(3, start: DateTime(2026, 2, 3)),
      ]);
      expect(cols.map((c) => c.label), [
        '03 Feb 2026',
        '30 Dec 2026',
        '02 Jan 2027',
      ]);
    });

    test('has no None column when everything is scheduled', () {
      final cols = buildDateColumns([task(1, start: DateTime(2026, 11, 20))]);
      expect(cols.map((c) => c.label), ['20 Nov 2026']);
    });

    test('is empty for no tasks', () => expect(buildDateColumns([]), isEmpty));

    test('orders cards like Odoo: priority desc, sequence, newest first', () {
      final day = DateTime(2026, 11, 20, 9);
      final cols = buildDateColumns([
        task(1, start: day, priority: 0, sequence: 5),
        task(2, start: day, priority: 2, sequence: 9),
        task(3, start: day, priority: 0, sequence: 1),
        task(4, start: day, priority: 0, sequence: 1),
        task(5, start: day, priority: 3, sequence: 9),
      ]);
      expect(cols.single.tasks.map((t) => t.id), [5, 2, 4, 3, 1]);
    });

    test('does not mutate the list it was given', () {
      final input = [task(1), task(2, start: DateTime(2026, 11, 20))];
      buildDateColumns(input);
      expect(input.map((t) => t.id), [1, 2]);
    });
  });

  group('progress', () {
    test('counts Done / Completed stages, not Cancelled or open ones', () {
      final col = KanbanColumn(
        key: 'k',
        label: 'k',
        tasks: [
          task(1, stage: 'Done'),
          task(2, stage: 'Completed'),
          task(3, stage: 'Cancelled'),
          task(4, stage: 'In Progress'),
          task(5, stage: 'New'),
        ],
      );
      expect(col.doneCount, 2);
    });

    test('isTaskDone ignores case', () {
      expect(isTaskDone(task(1, stage: 'DONE')), isTrue);
      expect(isTaskDone(task(1, stage: 'completed')), isTrue);
      expect(isTaskDone(task(1, stage: 'Planned')), isFalse);
    });
  });

  group('buildGroupColumns -- a chosen Group by', () {
    Map<String, List<TaskModel>> by(Map<String, int> counts) => {
      for (final e in counts.entries)
        e.key: [for (var i = 0; i < e.value; i++) task(i + 1)],
    };

    test('stages follow their sequence, not the order they were met', () {
      final cols = buildGroupColumns(
        TaskGroupBy.stage,
        by({'Done': 1, 'New': 2, 'In Progress': 1}),
        stageOrder: ['New', 'In Progress', 'Done'],
      );
      expect(cols.map((c) => c.label), ['New', 'In Progress', 'Done']);
    });

    test('an unknown stage goes last', () {
      final cols = buildGroupColumns(
        TaskGroupBy.stage,
        by({'No Stage': 1, 'New': 1}),
        stageOrder: ['New'],
      );
      expect(cols.map((c) => c.label), ['New', 'No Stage']);
    });

    test('deadlines run from none through overdue to later', () {
      final cols = buildGroupColumns(
        TaskGroupBy.deadline,
        by({
          'Later': 1,
          'This Week': 1,
          'Overdue': 1,
          'No Deadline': 1,
          'Today': 1,
          'This Month': 1,
        }),
      );
      expect(cols.map((c) => c.label), [
        'No Deadline',
        'Overdue',
        'Today',
        'This Week',
        'This Month',
        'Later',
      ]);
    });

    test('priority runs high to low', () {
      final grouped = {
        'No Priority': [task(1, priority: 0)],
        '★   Normal': [task(2, priority: 1)],
        '★★★ High': [task(3, priority: 3)],
        '★★  Medium': [task(4, priority: 2)],
      };
      final cols = buildGroupColumns(TaskGroupBy.priority, grouped);
      expect(cols.map((c) => c.tasks.first.priority), [3, 2, 1, 0]);
    });

    test('people and projects are alphabetical, the empty bucket last', () {
      final people = buildGroupColumns(
        TaskGroupBy.assignee,
        by({'Zoe': 1, 'Unassigned': 1, 'alice': 1, 'Bob': 1}),
      );
      expect(people.map((c) => c.label), ['alice', 'Bob', 'Zoe', 'Unassigned']);

      final projects = buildGroupColumns(
        TaskGroupBy.project,
        by({'No Project': 1, 'Beta': 1, 'Alpha': 1}),
      );
      expect(projects.map((c) => c.label), ['Alpha', 'Beta', 'No Project']);
    });

    test('a blank group name is labelled None, like Odoo', () {
      final cols = buildGroupColumns(TaskGroupBy.project, by({'': 1}));
      expect(cols.single.label, 'None');
    });
  });

  group('kanbanTagsOf', () {
    test('splits the comma-joined names Odoo returns', () {
      expect(
        kanbanTagsOf(task(1, tags: 'Architecture, Construction ,Design')),
        ['Architecture', 'Construction', 'Design'],
      );
    });

    test('empty and stray commas give no tags', () {
      expect(kanbanTagsOf(task(1, tags: '')), isEmpty);
      expect(kanbanTagsOf(task(1, tags: ' , ,')), isEmpty);
    });
  });

  group('kanbanAssigneesOf -- who gets whose photo', () {
    test('pairs ids with names by position when they line up', () {
      final people = kanbanAssigneesOf(
        task(1, assignee: 'Ann Lee, Bo Chen', ids: [7, 9]),
      );
      expect(people.map((p) => p.userId), [7, 9]);
      expect(people.map((p) => p.name), ['Ann Lee', 'Bo Chen']);
    });

    test('never guesses: a length mismatch means initials only, no ids', () {
      // One name couldn't be resolved, so position no longer identifies
      // anyone -- a photo here could belong to the wrong person.
      final people = kanbanAssigneesOf(
        task(1, assignee: 'Bo Chen', ids: [7, 9]),
      );
      expect(people.map((p) => p.userId), [null]);
      expect(people.map((p) => p.name), ['Bo Chen']);
    });

    test('a name containing a comma cannot misattribute a photo', () {
      // "Doe, John" splits into two names -> 3 names vs 2 ids -> no pairing.
      final people = kanbanAssigneesOf(
        task(1, assignee: 'Doe, John, Bo Chen', ids: [7, 9]),
      );
      expect(people.every((p) => p.userId == null), isTrue);
    });

    test('ids with no names at all still get their photos', () {
      final people = kanbanAssigneesOf(task(1, ids: [7, 9]));
      expect(people.map((p) => p.userId), [7, 9]);
      expect(people.map((p) => p.name), ['', '']);
    });

    test('names with no ids are shown as initials', () {
      final people = kanbanAssigneesOf(task(1, assignee: 'Ann Lee'));
      expect(people.single.userId, isNull);
      expect(people.single.name, 'Ann Lee');
    });

    test('nobody assigned gives nobody', () {
      expect(kanbanAssigneesOf(task(1)), isEmpty);
    });
  });
}
