/// One Odoo module the app can depend on: the name shown in the Apps list and
/// the technical name an administrator searches for.
class OdooModuleInfo {
  /// Name shown in the Odoo Apps list.
  final String title;
  /// Technical module name an administrator searches for.
  final String technical;
  const OdooModuleInfo(this.title, this.technical);

  /// e.g. `"Timesheets" (hr_timesheet)`
  String get label => '"$title" ($technical)';
}

/// Every "not installed" message in the app is built here, so each one names
/// the module the same way: its Apps name and its technical name.
class RequiredModules {
  const RequiredModules._();

  /// Timesheets module, which provides `account.analytic.line`.
  static const timesheets = OdooModuleInfo('Timesheets', 'hr_timesheet');
  /// Attendances module, which provides `hr.attendance` (check-in / check-out).
  static const attendance = OdooModuleInfo('Attendances', 'hr_attendance');
  /// Sales module, which provides `sale.order` and `sale.order.line`.
  static const sales = OdooModuleInfo('Sales', 'sale_management');
  /// Timer module, which provides `timer.timer` for running task timers.
  static const timer = OdooModuleInfo('Timer', 'timer');

  // Odoo 17-19.
  /// Field Service on Odoo 17-19, where visits are tasks.
  static const fieldServiceTasks = OdooModuleInfo('Field Service', 'industry_fsm');
  /// Field Service - Sale (Odoo 17-19), which adds products and quotations to a task.
  static const fieldServiceSale = OdooModuleInfo(
    'Field Service - Sale',
    'industry_fsm_sale',
  );
  /// Field Service - Worksheets (Odoo 17-19), which provides worksheet templates and reports.
  static const fieldServiceReport = OdooModuleInfo(
    'Field Service - Worksheets',
    'industry_fsm_report',
  );

  // Odoo 20.
  /// Field Service on Odoo 20, where visits are planning shifts (`planning.slot`).
  static const fieldServicePlanning = OdooModuleInfo(
    'Field Service',
    'planning_field_service',
  );
  /// Adds Project and Task to a shift.
  static const projectPlanning = OdooModuleInfo(
    'Project Planning',
    'project_forecast',
  );
  /// Field Service - Sale - Timesheet (Odoo 20), which links a timesheet line to a shift.
  static const fieldServiceTimesheet = OdooModuleInfo(
    'Field Service - Sale - Timesheet',
    'planning_field_service_sale_timesheet',
  );
  /// Field Service - Worksheets (Odoo 20).
  static const fieldServiceWorksheet = OdooModuleInfo(
    'Field Service - Worksheets',
    'planning_field_service_worksheet',
  );
  /// Field Service timesheets on Odoo 20: it joins Field Service, Project
  /// Planning and Timesheets, and installing it pulls in the rest
  /// (`hr_timesheet`, the Field Service project, the shift on a timesheet
  /// line). The app's timesheets need it.
  static const fieldServiceProjectTimesheets = OdooModuleInfo(
    'Project Forecast - Field Service - Sale',
    'project_timesheet_forecast_field_service_sale',
  );

  /// The Field Service app for whichever Odoo version is connected.
  static OdooModuleInfo fieldService(bool planning) =>
      planning ? fieldServicePlanning : fieldServiceTasks;

  /// Modules that make timesheets work on visits / tasks.
  static List<OdooModuleInfo> forTimesheets(bool planning) => planning
      ? const [fieldServiceProjectTimesheets]
      : const [timesheets];

  /// Joins the labels of [mods] with "and".
  static String _list(List<OdooModuleInfo> mods) =>
      mods.map((m) => m.label).join(' and ');

  /// "The "Timesheets" (hr_timesheet) module is not installed on this server."
  /// followed by what to do about it.
  static String notInstalled(
    List<OdooModuleInfo> mods, {
    String? feature,
    String server = 'this server',
  }) {
    final plural = mods.length > 1;
    final subject = plural
        ? 'The ${_list(mods)} modules are'
        : 'The ${mods.first.label} module is';
    final forFeature = feature == null
        ? ''
        : ' $feature requires ${plural ? 'them' : 'it'}.';
    return '$subject not installed on $server.$forFeature '
        'Please ask your administrator to install ${plural ? 'them' : 'it'}.';
  }

  /// Which module adds a field, for "Invalid field" errors (Odoo 20 shifts
  /// and their timesheets).
  static List<OdooModuleInfo>? forField(String model, String field) {
    switch ('$model.$field') {
      case 'planning.slot.project_id':
      case 'planning.slot.task_id':
        return const [projectPlanning];
      case 'account.analytic.line.planning_slot_id':
      case 'res.company.planning_project_id':
        return const [fieldServiceTimesheet];
    }
    return null;
  }

  /// Which module provides an Odoo model, for "model not found" errors.
  static List<OdooModuleInfo>? forModel(String model) {
    switch (model) {
      case 'account.analytic.line':
        return const [timesheets];
      case 'hr.attendance':
        return const [attendance];
      case 'timer.timer':
        return const [timer];
      case 'planning.slot':
        return const [fieldServicePlanning];
      case 'worksheet.template':
        return const [fieldServiceReport];
      case 'sale.order':
      case 'sale.order.line':
        return const [sales];
    }
    return null;
  }
}
