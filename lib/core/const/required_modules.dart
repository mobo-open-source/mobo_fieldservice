/// One Odoo module the app can depend on: the name shown in the Apps list and
/// the technical name an administrator searches for.
class OdooModuleInfo {
  final String title;
  final String technical;
  const OdooModuleInfo(this.title, this.technical);

  /// e.g. `"Timesheets" (hr_timesheet)`
  String get label => '"$title" ($technical)';
}

/// Every "not installed" message in the app is built here, so each one names
/// the module the same way: its Apps name and its technical name.
class RequiredModules {
  const RequiredModules._();

  static const timesheets = OdooModuleInfo('Timesheets', 'hr_timesheet');
  static const attendance = OdooModuleInfo('Attendances', 'hr_attendance');
  static const sales = OdooModuleInfo('Sales', 'sale_management');
  static const timer = OdooModuleInfo('Timer', 'timer');

  // Odoo 17-19.
  static const fieldServiceTasks = OdooModuleInfo('Field Service', 'industry_fsm');
  static const fieldServiceSale = OdooModuleInfo(
    'Field Service - Sale',
    'industry_fsm_sale',
  );
  static const fieldServiceReport = OdooModuleInfo(
    'Field Service - Worksheets',
    'industry_fsm_report',
  );

  // Odoo 20.
  static const fieldServicePlanning = OdooModuleInfo(
    'Field Service',
    'planning_field_service',
  );
  static const fieldServiceTimesheet = OdooModuleInfo(
    'Field Service - Sale - Timesheet',
    'planning_field_service_sale_timesheet',
  );
  static const fieldServiceWorksheet = OdooModuleInfo(
    'Field Service - Worksheets',
    'planning_field_service_worksheet',
  );

  /// The Field Service app for whichever Odoo version is connected.
  static OdooModuleInfo fieldService(bool planning) =>
      planning ? fieldServicePlanning : fieldServiceTasks;

  /// Modules that make timesheets work on visits / tasks.
  static List<OdooModuleInfo> forTimesheets(bool planning) => planning
      ? const [timesheets, fieldServiceTimesheet]
      : const [timesheets];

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
