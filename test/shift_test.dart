import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/shifts/model/shift_model.dart';
import 'package:mobo_feild_service/features/shifts/provider/shift_list_provider.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:mobo_feild_service/features/shifts/widgets/shift_widgets.dart';

/// Odoo 20 shift pages: parsing, the values a save sends, the list domain
/// and the list provider. Odoo 17-19 never use any of this.
void main() {
  const allFields = {
    'name',
    'partner_id',
    'role_id',
    'resource_ids',
    'project_id',
    'task_id',
    'priority',
    'under_warranty',
    'partner_phone',
  };

  Map<String, dynamic> slotRow({Map<String, dynamic> extra = const {}}) => {
    'id': 411,
    'display_name': 'Abigail Peterson - Management 💬',
    'name': 'abdba\nsample data',
    'state': '1_draft',
    'start_datetime': '2026-11-17 03:30:00',
    'end_datetime': '2026-11-17 11:30:00',
    'allocated_hours': 8.0,
    'break_time': 0.0,
    'resource_ids': [7],
    'user_ids': [2],
    'role_id': [3, 'Management'],
    'project_id': [5, 'Field Service'],
    'task_id': false,
    'partner_id': [11, 'Abigail Peterson'],
    'partner_phone': '(555)-233-3393',
    'priority': '0',
    'sale_line_id': false,
    'under_warranty': false,
    'company_id': [1, 'YourCompany'],
    ...extra,
  };

  group('ShiftModel', () {
    test('reads a planning.slot row like the web form shows it', () {
      final s = ShiftModel.fromMap(
        slotRow(),
        resourceNames: const {7: ShiftResource(7, 'Mitchell Admin')},
      );
      expect(s.title, 'Abigail Peterson - Management', reason: '💬 dropped');
      expect(s.note, 'abdba\nsample data');
      expect(s.state, ShiftState.draft);
      expect(s.state.label, 'Draft');
      expect(s.start, DateTime.utc(2026, 11, 17, 3, 30).toLocal());
      expect(s.end, DateTime.utc(2026, 11, 17, 11, 30).toLocal());
      expect(s.resources.single.name, 'Mitchell Admin');
      expect(s.role?.name, 'Management');
      expect(s.project?.name, 'Field Service');
      expect(s.task, isNull);
      expect(s.partner?.name, 'Abigail Peterson');
      expect(s.partnerPhone, '(555)-233-3393');
      expect(s.company?.name, 'YourCompany');
      expect(s.hasProject && s.hasTask && s.hasPhone, isTrue);
    });

    test('fields the server lacks are flagged, not guessed', () {
      final row = slotRow()
        ..remove('project_id')
        ..remove('task_id')
        ..remove('under_warranty');
      final s = ShiftModel.fromMap(row);
      expect(s.hasProject, isFalse, reason: 'no project_forecast');
      expect(s.hasTask, isFalse);
      expect(s.hasWarranty, isFalse);
      expect(s.resources.single.name, 'Resource #7', reason: 'unresolved id');
    });

    test('Publish and Complete follow Odoo\'s button rules', () {
      final draft = ShiftModel.fromMap(slotRow());
      expect(draft.canPublish, isTrue);
      expect(draft.canComplete, isFalse);

      final undated = ShiftModel.fromMap(
        slotRow(extra: {'start_datetime': false, 'end_datetime': false}),
      );
      expect(undated.canPublish, isFalse, reason: 'needs both dates');

      final onlyEquipment = ShiftModel.fromMap(
        slotRow(),
        resourceNames: const {7: ShiftResource(7, 'Crane', isMaterial: true)},
      );
      expect(onlyEquipment.canPublish, isFalse);

      final running = ShiftModel.fromMap(
        slotRow(extra: {'state': '3_in_progress'}),
      );
      expect(running.canPublish, isFalse);
      expect(running.canComplete, isTrue);
      expect(
        ShiftModel.fromMap(
          slotRow(extra: {'state': '3_in_progress', 'partner_id': false}),
        ).canComplete,
        isFalse,
        reason: 'Complete needs a customer',
      );
    });

    test('dates and hours read like the web form', () {
      final start = DateTime(2026, 11, 17, 8);
      expect(
        ShiftModel.formatRange(start, DateTime(2026, 11, 17, 16)),
        'Nov 17, 8:00 AM → 4:00 PM',
      );
      expect(
        ShiftModel.formatRange(start, DateTime(2026, 11, 18, 2)),
        'Nov 17, 8:00 AM → Nov 18, 2:00 AM',
      );
      expect(ShiftModel.formatHours(8), '8h');
      expect(ShiftModel.formatHours(7.5), '7h 30m');
      expect(ShiftModel.formatHours(0.75), '45m');
      expect(ShiftModel.toOdooUtc(DateTime.utc(2026, 11, 17, 3, 30).toLocal()),
          '2026-11-17 03:30:00');
    });

    test('priority is clamped to Odoo\'s 0-3 stars', () {
      expect(ShiftModel.fromMap(slotRow(extra: {'priority': '3'})).priority, 3);
      expect(ShiftModel.fromMap(slotRow(extra: {'priority': '9'})).priority, 3);
      expect(ShiftModel.fromMap(slotRow(extra: {'priority': false})).priority, 0);
    });
  });

  group('ShiftDraft.toVals', () {
    final start = DateTime.utc(2026, 11, 17, 3, 30).toLocal();
    final end = DateTime.utc(2026, 11, 17, 11, 30).toLocal();

    test('a create sends only what was filled in', () {
      final vals = ShiftDraft(start: start, end: end).toVals(
        allFields,
        create: true,
      );
      expect(vals['start_datetime'], '2026-11-17 03:30:00');
      expect(vals['end_datetime'], '2026-11-17 11:30:00');
      expect(vals['resource_ids'], [
        [6, 0, <int>[]],
      ], reason: 'no resources = an Open Shift');
      for (final f in [
        'partner_id',
        'role_id',
        'project_id',
        'task_id',
        'name',
        'allocated_hours',
        'under_warranty',
        'partner_phone',
      ]) {
        expect(vals.containsKey(f), isFalse, reason: f);
      }
      expect(vals['priority'], '0');
    });

    test('a write clears emptied fields with false', () {
      final vals = ShiftDraft(start: start, end: end).toVals(
        allFields,
        create: false,
      );
      expect(vals['partner_id'], false);
      expect(vals['role_id'], false);
      expect(vals['project_id'], false);
      expect(vals['task_id'], false);
      expect(vals['name'], false);
    });

    test('a task is never sent with its project cleared', () {
      final vals = ShiftDraft(start: start, end: end, taskId: 9).toVals(
        allFields,
        create: false,
      );
      expect(vals['task_id'], 9);
      expect(vals.containsKey('project_id'), isFalse,
          reason: 'Odoo fills the project in from the task');

      final both = ShiftDraft(start: start, end: end, taskId: 9, projectId: 5)
          .toVals(allFields, create: true);
      expect(both['project_id'], 5);
      expect(both['task_id'], 9);
    });

    test('Project and Task are left out without project_forecast', () {
      final vals = ShiftDraft(start: start, end: end, projectId: 5, taskId: 9)
          .toVals(allFields.difference({'project_id', 'task_id'}),
              create: false);
      expect(vals.containsKey('project_id'), isFalse);
      expect(vals.containsKey('task_id'), isFalse);
    });

    test('allocated time, phone and warranty only when given', () {
      final vals = ShiftDraft(
        start: start,
        end: end,
        partnerId: 11,
        phone: ' 555 ',
        allocatedHours: 4,
        underWarranty: true,
        priority: 5,
        note: '  Install VoIP desk phones  ',
        resourceIds: const [7, 8],
      ).toVals(allFields, create: true);
      expect(vals['partner_id'], 11);
      expect(vals['partner_phone'], '555');
      expect(vals['allocated_hours'], 4);
      expect(vals['under_warranty'], true);
      expect(vals['priority'], '3');
      expect(vals['name'], 'Install VoIP desk phones');
      expect(vals['resource_ids'], [
        [6, 0, [7, 8]],
      ]);

      final noPartner = ShiftDraft(start: start, end: end, phone: '555')
          .toVals(allFields, create: true);
      expect(noPartner.containsKey('partner_phone'), isFalse);
    });
  });

  group('ShiftService.listDomain', () {
    test('scheduled shifts only, like Odoo\'s Planning lists', () {
      expect(ShiftService.listDomain(available: allFields), [
        ['start_datetime', '!=', false],
        ['end_datetime', '!=', false],
      ]);
    });

    test('My Shifts is Odoo\'s own filter, states are codes', () {
      final d = ShiftService.listDomain(
        available: allFields,
        myUserId: 2,
        states: {ShiftState.inProgress, ShiftState.scheduled},
      );
      expect(d, anyElement(equals(['user_ids', '=', 2])));
      expect(
        d,
        anyElement(
          equals([
            'state',
            'in',
            ['2_published', '3_in_progress'],
          ]),
        ),
      );
    });

    test('search ORs every searchable field the server has', () {
      final d = ShiftService.listDomain(available: allFields, search: ' pipe ');
      final leaves = d.whereType<List>().where((l) => l[1] == 'ilike').toList();
      expect(leaves.map((l) => l[0]), [
        'name',
        'partner_id',
        'role_id',
        'resource_ids',
        'project_id',
        'task_id',
      ]);
      expect(leaves.every((l) => l[2] == 'pipe'), isTrue);
      expect(d.where((t) => t == '|').length, leaves.length - 1);

      final noForecast = ShiftService.listDomain(
        available: allFields.difference({'project_id', 'task_id'}),
        search: 'pipe',
      );
      expect(noForecast.where((t) => t == '|').length, 3);
    });

    test('the Task field lists the project\'s non-template tasks', () {
      expect(ShiftService.taskDomain(projectId: 5), [
        ['project_id', '=', 5],
        ['is_template', '=', false],
      ]);
      expect(ShiftService.taskDomain(), [
        ['is_template', '=', false],
      ], reason: 'no project yet: every task');
      expect(ShiftService.taskDomain(hasTemplates: false, search: 'leak'), [
        ['name', 'ilike', 'leak'],
      ]);
    });
  });

  test('a refused Publish surfaces the server\'s message', () {
    expect(ShiftService.notificationError(null), isNull);
    expect(
      ShiftService.notificationError({
        'type': 'ir.actions.client',
        'params': {'type': 'success', 'message': 'Shift sent'},
      }),
      isNull,
    );
    expect(
      ShiftService.notificationError({
        'params': {
          'type': 'danger',
          'message': 'This shift is already completed.',
        },
      }),
      'This shift is already completed.',
    );
    expect(
      ShiftService.notificationError({
        'params': {'type': 'warning', 'title': 'Nothing to reset'},
      }),
      'Nothing to reset',
    );
  });

  test('task picker groups follow the stage order, folded ones known', () {
    const newStage = ShiftRef(1, 'New');
    const progress = ShiftRef(2, 'In Progress');
    const cancelled = ShiftRef(3, 'Cancelled');
    final choices = TaskChoices(
      const [
        TaskChoice(id: 10, name: 'Find and fix leak', stage: progress),
        TaskChoice(id: 11, name: 'Boiler maintenance', stage: newStage),
        TaskChoice(id: 12, name: 'Old job', stage: cancelled),
        TaskChoice(id: 13, name: 'No stage task'),
        TaskChoice(id: 14, name: 'Check joints', stage: newStage),
      ],
      const {3},
      const {1: 1, 2: 2, 3: 9},
    );
    final groups = choices.byStage;
    expect(groups.map((g) => g.$1?.name), [
      'New',
      'In Progress',
      'Cancelled',
      null,
    ]);
    expect(groups.first.$2.map((t) => t.id), [11, 14]);
    expect(choices.foldedStageIds, {3});
    expect(
      const TaskChoice(id: 10, name: 'X', project: ShiftRef(5, 'FS')).toResult(),
      {
        'id': 10,
        'name': 'X',
        'project_id': [5, 'FS'],
      },
    );
  });

  group('ShiftListProvider', () {
    test('pages, filters, groups and resets', () async {
      final service = _FakeShiftService(total: 45);
      final p = ShiftListProvider(service: service);
      await p.init();
      expect(p.mine, isTrue, reason: 'My Shifts on by default');
      expect(service.lastMine, isTrue);
      expect(p.paginationText, '1–20 / 45');
      expect(p.totalPages, 3);

      p.nextPage();
      await Future<void>.delayed(Duration.zero);
      expect(service.lastOffset, 20);
      expect(p.paginationText, '21–40 / 45');

      await p.applyFilters(
        mine: false,
        states: {ShiftState.draft},
        groupBy: ShiftGroupBy.status,
      );
      expect(p.page, 1, reason: 'a new filter starts on page 1');
      expect(service.lastStates, {ShiftState.draft});
      expect(service.lastMine, isFalse);
      expect(p.filterCount, 1);
      expect(p.grouped.keys, ['Draft']);

      p.reset();
      expect(p.hasFetched, isFalse);
      expect(p.shifts, isEmpty);
      expect(p.mine, isTrue);
      expect(p.groupBy, ShiftGroupBy.none);
      p.dispose();
    });

    test('Status groups come in the status order, not the list order',
        () async {
      final p = ShiftListProvider(
        service: _FakeShiftService(
          total: 0,
          rows: [
            ShiftModel(id: 1, displayName: 'A', state: ShiftState.completed),
            ShiftModel(id: 2, displayName: 'B', state: ShiftState.scheduled),
            ShiftModel(id: 3, displayName: 'C', state: ShiftState.draft),
            ShiftModel(id: 4, displayName: 'D', state: ShiftState.scheduled),
          ],
        ),
      );
      await p.applyFilters(
        mine: false,
        states: const {},
        groupBy: ShiftGroupBy.status,
      );
      expect(p.grouped.keys, ['Draft', 'Scheduled', 'Completed']);
      expect(p.grouped['Scheduled']!.map((s) => s.id), [2, 4]);
      p.dispose();
    });

    test('a failed silent refresh keeps the list on screen', () async {
      final service = _FakeShiftService(total: 3);
      final p = ShiftListProvider(service: service);
      await p.init();
      service.fail = true;
      await p.refresh();
      expect(p.shifts, hasLength(3));
      expect(p.error, isNull);
      p.dispose();
    });
  });

  testWidgets('an empty Resources field reads "Open Shift"', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ShiftResourceChips(resources: [], isDark: false),
        ),
      ),
    );
    expect(find.text('Open Shift'), findsOneWidget);
  });
}

class _FakeShiftService extends ShiftService {
  _FakeShiftService({required this.total, this.rows});
  final int total;

  /// The exact page to return, instead of [total] generated shifts.
  final List<ShiftModel>? rows;
  bool fail = false;
  int? lastOffset;
  bool? lastMine;
  Set<ShiftState>? lastStates;

  @override
  Future<ShiftPage> fetchShifts({
    String search = '',
    Set<ShiftState> states = const {},
    bool mine = false,
    int offset = 0,
    int limit = 20,
    bool withTask = false,
    String sortBy = ShiftService.newestFirst,
  }) async {
    if (fail) throw Exception('offline');
    lastOffset = offset;
    lastMine = mine;
    lastStates = states;
    final given = rows;
    if (given != null) return ShiftPage(given, given.length);
    final count = (total - offset).clamp(0, limit);
    return ShiftPage([
      for (var i = 0; i < count; i++)
        ShiftModel(
          id: offset + i + 1,
          displayName: 'Shift ${offset + i + 1}',
          state: states.isEmpty ? ShiftState.scheduled : states.first,
        ),
    ], total);
  }
}
