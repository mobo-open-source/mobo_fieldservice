import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobo_feild_service/core/services/fsm_gateway.dart';
import 'package:mobo_feild_service/core/services/module_probe.dart';
import 'package:mobo_feild_service/features/dashboard/model/dashboard_task_model.dart';
import 'package:mobo_feild_service/features/dashboard/model/task_stats_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/task_stats_provider.dart';
import 'package:mobo_feild_service/features/dashboard/services/task_stats_service.dart';
import 'package:mobo_feild_service/features/tasks/model/task_kanban.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// A fake server: [installed] modules for an administrator, [models] with
/// their fields for `fields_get`. A non-administrator ([admin] false) is
/// refused the module list, as Odoo refuses it.
class _Server {
  final bool admin;
  final Set<String> installed;
  final Map<String, Set<String>> models;
  final List<String> calls = [];

  _Server({
    required this.admin,
    this.installed = const {},
    this.models = const {},
  });

  Future<dynamic> call(Map<String, dynamic> payload) async {
    final model = payload['model'] as String;
    final method = payload['method'] as String;
    calls.add('$model.$method');
    if (model == 'ir.module.module') {
      if (!admin) {
        throw OdooException({
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.AccessError',
            'message':
                "You are not allowed to access 'Module' (ir.module.module) "
                'records.',
          },
        });
      }
      final wanted = ((payload['args'] as List).first as List).first as List;
      return [
        for (final n in wanted.last as List)
          if (installed.contains(n)) {'name': n},
      ];
    }
    if (method == 'fields_get') {
      final fields = models[model];
      if (fields == null) {
        throw OdooException({
          'message': 'Odoo Server Error',
          'data': {'name': 'builtins.KeyError', 'message': "'$model'"},
        });
      }
      return {for (final f in fields) f: {'type': 'char'}};
    }
    throw UnimplementedError('$model.$method');
  }
}

const _wanted = ['industry_fsm', 'planning_field_service', 'hr_attendance'];

void main() {
  group('Modules, for every user', () {
    test('an administrator gets the module list itself', () async {
      final server = _Server(admin: true, installed: {'industry_fsm'});
      expect(
        await ModuleProbe.installed(_wanted, call: server.call),
        {'industry_fsm'},
      );
      expect(server.calls, ['ir.module.module.search_read']);
    });

    test('Odoo 18 technician (Marc Demo): told from the fields, not refused',
        () async {
      final server = _Server(
        admin: false,
        models: {
          'project.task': {'name', 'is_fsm', 'is_closed', 'state'},
          'hr.attendance': {'check_in'},
        },
      );
      expect(
        await ModuleProbe.installed(_wanted, call: server.call),
        {'industry_fsm', 'hr_attendance'},
      );
    });

    test('Odoo 20 technician: Planning Field Service, not Odoo 17-19',
        () async {
      final server = _Server(
        admin: false,
        models: {
          'project.task': {'name', 'state'},
          'planning.slot': {'partner_id', 'partner_zip', 'state'},
        },
      );
      expect(
        await ModuleProbe.installed(_wanted, call: server.call),
        {'planning_field_service'},
      );
    });

    test('Odoo 20 Field Service timesheets need both of their fields',
        () async {
      final without = _Server(
        admin: false,
        models: {
          'planning.slot': {'partner_zip'},
          'res.company': {'name', 'planning_project_id'},
        },
      );
      expect(
        await ModuleProbe.isInstalled(
          'project_timesheet_forecast_field_service_sale',
          call: without.call,
        ),
        isFalse,
      );
      final with_ = _Server(
        admin: false,
        models: {
          'planning.slot': {'partner_zip', 'project_id'},
          'res.company': {'name', 'planning_project_id'},
        },
      );
      expect(
        await ModuleProbe.isInstalled(
          'project_timesheet_forecast_field_service_sale',
          call: with_.call,
        ),
        isTrue,
      );
    });

    test('no connection is not "not installed"', () async {
      Future<dynamic> offline(Map<String, dynamic> _) async =>
          throw Exception('SocketException: Failed host lookup');
      await expectLater(
        ModuleProbe.installed(_wanted, call: offline),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('Fields, for every user', () {
    test('read with fields_get on the model', () async {
      final server = _Server(
        admin: false,
        models: {
          'project.task': {'is_closed', 'state'},
        },
      );
      expect(
        await ModuleProbe.hasField('project.task', 'is_closed',
            call: server.call),
        isTrue,
      );
      expect(
        await ModuleProbe.hasField('project.task', 'fsm_done',
            call: server.call),
        isFalse,
      );
      expect(server.calls, everyElement('project.task.fields_get'));
    });

    test('a model the server lacks has no fields', () async {
      final server = _Server(admin: false);
      expect(
        await ModuleProbe.modelFields('timer.timer', call: server.call),
        isNull,
      );
    });
  });

  group('A task marked done keeps its stage, and shows Done', () {
    TaskModel task({String stage = 'New', String state = ''}) => TaskModel(
      id: 1,
      name: 'QA_Flow_Marc',
      projectName: 'Field Service',
      stageName: stage,
      state: state,
      assigneeName: '',
      createDate: '',
      partnerName: '',
      partnerStreet: '',
      partnerCity: '',
      partnerCountry: '',
      partnerPhone: '',
      scheduledStart: '',
      scheduledEnd: '',
      deadline: '',
      priority: 0,
      description: '',
      allocatedHours: 0,
      effectiveHours: 0,
      remainingHours: 0,
      tagNames: '',
      underWarranty: false,
    );

    test('the badge says Done, not the stage', () {
      expect(task(state: '1_done').statusLabel, 'Done');
      expect(task(state: '1_canceled').statusLabel, 'Cancelled');
      expect(task(state: '01_in_progress').statusLabel, 'New');
      expect(task().statusLabel, 'New');
    });

    test('done by its state (Odoo 17+), by its stage only without one', () {
      expect(isTaskDone(task(state: '1_done')), isTrue);
      expect(isTaskDone(task(stage: 'Done', state: '01_in_progress')), isFalse);
      expect(isTaskDone(task(stage: 'Done')), isTrue);
    });

    test('the dashboard card too', () {
      DashboardTask card(String state) => DashboardTask(
        id: 1,
        name: 'QA_Flow_Marc',
        projectName: '',
        stageName: 'New',
        state: state,
        assigneeName: '',
        partnerName: '',
        partnerAddress: '',
        deadline: '',
        scheduledStart: '',
        scheduledEnd: '',
        priority: 0,
        partnerLat: 0,
        partnerLng: 0,
      );
      expect(card('1_done').statusLabel, 'Done');
      expect(card('').statusLabel, 'New');
    });
  });

  group('Active / Completed are never guessed', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      ModuleProbe.reset();
      OdooSessionManager.resetServerCaches();
    });

    test('no answer from the server is an error, not "count by stage"',
        () async {
      // No session: the field list can't be read.
      await expectLater(
        OdooSessionManager.hasStateBasedClosing(),
        throwsA(anything),
      );
      await expectLater(
        OdooSessionManager.hasTaskTemplateAncestorField(strict: true),
        throwsA(anything),
      );
    });

    test('elsewhere it still answers "no" and asks again next time',
        () async {
      expect(await OdooSessionManager.hasProjectTaskField('state'), isFalse);
      await expectLater(
        OdooSessionManager.hasProjectTaskField('state', strict: true),
        throwsA(anything),
      );
    });
  });

  group('Active / Completed: one definition for the tiles and the list', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      OdooSessionManager.resetServerCaches();
      FsmGateway.debugSetPlanning(false);
    });

    test('Odoo 18/19: by the state (is_closed), not fsm_done', () async {
      ModuleProbe.debugSetFields(
        'project.task',
        {'is_closed', 'state', 'fsm_done', 'stage_id'},
      );
      expect(await OdooSessionManager.taskClosedDomain(closed: true), [
        ['is_closed', '=', true],
      ]);
      expect(await OdooSessionManager.taskClosedDomain(closed: false), [
        ['is_closed', '=', false],
      ]);
    });

    test('Odoo 17: the state values', () async {
      ModuleProbe.debugSetFields('project.task', {'state', 'fsm_done'});
      expect(await OdooSessionManager.taskClosedDomain(closed: true), [
        ['state', 'in', ['1_done', '1_canceled']],
      ]);
    });

    test('Odoo 16, no state: the Done stage', () async {
      ModuleProbe.debugSetFields('project.task', {'fsm_done', 'stage_id'});
      expect(await OdooSessionManager.taskClosedDomain(closed: true), [
        '|',
        ['stage_id.fold', '=', true],
        ['stage_id.name', 'ilike', 'done'],
      ]);
      expect(
        (await OdooSessionManager.taskClosedDomain(closed: false)).first,
        '!',
      );
    });

    test('Odoo 20: the shift state, through fsm_done', () async {
      FsmGateway.debugSetPlanning(true);
      expect(await OdooSessionManager.taskClosedDomain(closed: true), [
        ['fsm_done', '=', true],
      ]);
      FsmGateway.debugSetPlanning(false);
    });
  });

  group('A module installed while the app is open', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      OdooSessionManager.resetServerCaches();
      FsmGateway.debugSetPlanning(false);
    });

    test('pull-to-refresh asks the server what it has again', () async {
      // What the app learned before the module was installed.
      ModuleProbe.debugSetFields('project.task', {'state'});
      expect(
        await OdooSessionManager.hasProjectTaskField('state', strict: true),
        isTrue,
      );

      OdooSessionManager.recheckServer();

      // Forgotten: the next check goes to the server (none here, so it
      // fails instead of repeating the old answer).
      await expectLater(
        OdooSessionManager.hasProjectTaskField('state', strict: true),
        throwsA(anything),
      );
    });

    test('the Odoo series is kept (shifts stay shifts)', () async {
      FsmGateway.debugSetPlanning(true);
      OdooSessionManager.recheckServer();
      expect(FsmGateway.isPlanningCached, isTrue);
      FsmGateway.debugSetPlanning(false);
    });
  });

  group('Task Overview', () {
    test('a first load that failed is retried when the tab is shown again',
        () async {
      final service = _FlakyStats();
      final provider = TaskStatsProvider(service: service);

      await provider.fetch();
      expect(provider.isInitialized, isFalse);
      expect(provider.error, isNotNull);

      await provider.refreshIfStale();
      expect(provider.isInitialized, isTrue);
      expect(provider.stats.completedTasks, 2);
      expect(service.calls, 2);
    });
  });
}

/// Fails the first time (e.g. at start-up, before the session is ready).
class _FlakyStats extends TaskStatsService {
  int calls = 0;

  @override
  Future<TaskStats> fetchTaskStats() async {
    calls++;
    if (calls == 1) throw Exception('Session Expired');
    return const TaskStats(
      activeTasks: 8,
      assignedTasks: 10,
      completedTasks: 2,
      totalTasks: 23,
    );
  }
}
