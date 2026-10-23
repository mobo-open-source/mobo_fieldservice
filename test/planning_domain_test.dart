import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/fsm_gateway.dart';

void main() {
  const all = {
    'intervention_effective_hours',
    'under_warranty',
  };

  test('task domains translate onto planning.slot', () {
    final inProgress = PlanningDomain.translate([
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
      ['user_ids', 'in', [2]],
      ['stage_id.name', 'in', ['In Progress', 'Ongoing']],
    ], all);
    expect(inProgress.first, ['partner_id', '!=', false]);
    expect(inProgress.last, ['state', 'in', ['3_in_progress']]);
    expect(
      inProgress.any((e) => e.toString() == '[user_ids, in, [2]]'),
      isTrue,
    );

    expect(
      PlanningDomain.translate([
        ['stage_id.fold', '=', true],
      ]).last,
      ['state', '=', '4_completed'],
    );
    expect(
      PlanningDomain.translate([
        ['fsm_done', '=', false],
      ]).last,
      ['state', '!=', '4_completed'],
    );
    // structure is preserved when a task-only leaf is dropped inside a `|`
    final d = PlanningDomain.translate([
      '|',
      ['is_fsm', '=', true],
      ['stage_id.name', 'ilike', 'cancel'],
    ]);
    expect(d[1], '|');
    expect(d.length, 4);
    // archived filter cannot match a slot
    expect(
      PlanningDomain.translate([
        ['active', '=', false],
      ]).last,
      ['id', '=', 0],
    );
    // date-only upper bound becomes end of day on a datetime field
    expect(
      PlanningDomain.translate([
        ['date_deadline', '<=', '2026-10-10'],
      ]).last,
      ['end_datetime', '<=', '2026-10-10 23:59:59'],
    );
    // an optional add-on field that this server lacks is dropped, not sent
    expect(
      PlanningDomain.translate([
        ['effective_hours', '>', 0],
      ], const {}).last,
      ['id', '>', 0],
    );
  });

  test('slot rows are reshaped like project.task rows', () {
    final t = PlanningDomain.toTaskMap({
      'id': 7,
      'name': 'Fix router',
      'display_name': '',
      'role_id': [1, 'Technician'],
      'state': '3_in_progress',
      'user_ids': [2],
      'partner_id': [11, 'Gemini Furniture'],
      'start_datetime': '2026-10-06 04:00:00',
      'end_datetime': '2026-10-06 06:00:00',
      'priority': '2',
      'allocated_hours': 4.0,
      'intervention_effective_hours': 1.5,
    });
    expect(t['name'], 'Fix router');
    expect(t['stage_id'], [3, 'In Progress']);
    expect(t['project_id'], [1, 'Technician']);
    expect(t['remaining_hours'], 2.5);
    expect(t['display_mark_as_done_primary'], true);
    expect(t['is_fsm'], true);
    expect(t['date_deadline'], '2026-10-06 06:00:00');

    final bare = PlanningDomain.toTaskMap({
      'id': 9,
      'name': false,
      'state': '1_draft',
      'role_id': false,
      'partner_id': [11, 'X'],
    });
    expect(bare['name'], 'Visit #9');
    expect(bare['project_id'], [0, 'Field Service']);
    expect(bare['stage_id'], [1, 'New']);
  });

  test('dump translated domains for a live check', () {
    final cases = {
      'inProgress': PlanningDomain.translate([
        ['is_fsm', '=', true],
        ['user_ids', 'in', [1]],
        ['stage_id.name', 'in', ['In Progress', 'Ongoing']],
      ], all),
      'done': PlanningDomain.translate([
        ['user_ids', 'in', [1]],
        ['fsm_done', '=', true],
      ], all),
      'search': PlanningDomain.translate([
        ['name', 'ilike', 'gemini'],
        ['stage_id.name', 'ilike', 'plan'],
      ], all),
      'overdue': PlanningDomain.translate([
        '&',
        ['date_deadline', '!=', false],
        ['date_deadline', '<', '2030-01-01'],
      ], all),
    };
    File('/tmp/translated_domains.json').writeAsStringSync(jsonEncode(cases));
  });
}
