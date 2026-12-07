import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/fsm_gateway.dart';

/// True when [domain] is a well-formed Odoo prefix domain (a sequence of
/// complete expressions, implicitly ANDed).
bool wellFormed(List<dynamic> domain) {
  var need = 0; // operands still owed to the expression being read
  for (final t in domain) {
    if (t is String) {
      if (t == '&' || t == '|') {
        need += need == 0 ? 2 : 1;
      } else if (t == '!') {
        need += need == 0 ? 1 : 0;
      }
    } else {
      if (need > 0) need--;
    }
  }
  return need == 0;
}

void main() {
  const available = <String>{'priority', 'start_datetime', 'end_datetime'};

  test('stage + several other filters still translate to a well-formed slot domain', () {
    final domain = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      ['display_in_project', '=', true],
      // Stage filter chosen in the sheet.
      ['stage_id', 'in', [3]],
      // Other filters, AND-chained the way TaskService builds them.
      '&',
      '&',
      '&',
      [
        'user_ids',
        'in',
        [2],
      ],
      '|',
      ['priority', '=', '0'],
      ['priority', '=', '1'],
      '&',
      ['date_deadline', '!=', false],
      ['date_deadline', '<', '2026-10-26'],
      ['stage_id.fold', '=', false],
    ];
    final out = PlanningDomain.translate(domain, available);
    expect(wellFormed(out), isTrue, reason: out.toString());
    // The stage filter became a state restriction on the slot.
    expect(out.toString(), contains('3_in_progress'));
  });
}
