import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';

/// View Report (Odoo 17-19): what Odoo's `action_send_report` answers, and
/// which mail template the report is read from.
void main() {
  // The usual answer: the "Send Field Service Report" compose action.
  final compose = {
    'name': 'Send Field Service Report',
    'type': 'ir.actions.act_window',
    'res_model': 'mail.compose.message',
    'target': 'new',
    'context': {
      'default_composition_mode': 'comment',
      'default_model': 'project.task',
      'default_res_ids': [7],
      'default_template_id': 42,
      'fsm_mark_as_sent': true,
    },
  };

  test('the compose action: the template is in its own context', () {
    // This is what every user gets once the company has a report layout --
    // it failed with "No report action found in response".
    expect(TaskService.reportTemplateIdFrom(compose), 42);
  });

  test('the same action wrapped by the report-layout wizard', () {
    // An administrator whose company has no report layout yet.
    final wizard = {
      'type': 'ir.actions.act_window',
      'res_model': 'base.document.layout',
      'context': {'report_action': compose},
    };
    expect(TaskService.reportTemplateIdFrom(wizard), 42);
  });

  test('nothing to report: Odoo\'s own message', () {
    final notification = {
      'type': 'ir.actions.client',
      'tag': 'display_notification',
      'params': {'message': 'There are no reports to send.', 'type': 'danger'},
    };
    expect(
      () => TaskService.reportTemplateIdFrom(notification),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('There are no reports to send.'),
        ),
      ),
    );
  });

  test('an answer with no template is an error, not a crash', () {
    expect(
      () => TaskService.reportTemplateIdFrom({'context': {}}),
      throwsA(isA<Exception>()),
    );
    expect(
      () => TaskService.reportTemplateIdFrom({'type': 'ir.actions.act_window'}),
      throwsA(isA<Exception>()),
    );
    expect(() => TaskService.reportTemplateIdFrom(false), throwsA(isA<Exception>()));
    expect(() => TaskService.reportTemplateIdFrom(null), throwsA(isA<Exception>()));
  });
}
