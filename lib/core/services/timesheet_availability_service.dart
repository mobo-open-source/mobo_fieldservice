import '../const/required_modules.dart';
import 'package:flutter/foundation.dart';

import 'fsm_gateway.dart';
import 'odoo_session_manager.dart';
import 'planning_fsm_service.dart';

/// Whether logging time (by timer or manually) is available at all on the
/// connected server -- distinct from a specific task simply having no
/// entries yet.
///
/// False means either:
///  * Classic Odoo (17-19): the `hr_timesheet` module isn't installed.
///  * Odoo 20 Planning: there's no project to book a timesheet line
///    against at all -- see [PlanningFsmService.timesheetProjectId] for
///    the two things it tries (the company's own Field Service project,
///    then any project with timesheets enabled) before concluding this.
class TimesheetAvailabilityService {
  const TimesheetAvailabilityService._();

  /// Names the module(s) the connected Odoo version needs for timesheets:
  /// `hr_timesheet`, plus (Odoo 20) the Field Service - Sale - Timesheet
  /// add-on that creates the Field Service project.
  static String get unavailableMessage => RequiredModules.notInstalled(
    RequiredModules.forTimesheets(FsmGateway.isPlanningCached),
    feature: 'Timesheets',
  );

  /// Only ever holds `true` -- see [isAvailable] for why a negative result
  /// is deliberately never cached.
  static bool? _available;

  /// Live view of the last known result, for widgets that are kept alive
  /// for the whole session (e.g. the FABs and the Dashboard's Work
  /// Management card, inside HomeScaffold's IndexedStack) and so would
  /// otherwise never see a later recheck's result -- HomeScaffold's
  /// app-resume handler re-runs [isAvailable] and this is how that one
  /// recheck reaches every listener at once, instead of each widget
  /// needing its own lifecycle observer. Starts `true` (assume available
  /// until checked) to match this service's own fail-open default.
  static final ValueNotifier<bool> availableNotifier = ValueNotifier(true);

  /// Forget the detection — call on logout / account switch, like the
  /// other per-server caches (`FsmGateway.reset()`, ...).
  static void reset() {
    _available = null;
    availableNotifier.value = true;
  }

  /// A `true` result is cached permanently (module installs / Field
  /// Service project setup aren't expected to change mid-session, and this
  /// avoids re-checking on every FAB/screen that asks). A `false` or
  /// failed check is deliberately NOT cached: unlike module installation,
  /// "is a Field Service project configured" is exactly the kind of thing
  /// an administrator fixes WHILE the app is already open on Odoo 20
  /// Planning, and a transient RPC hiccup on the very first check used to
  /// get cached as a permanent "unavailable" -- both previously left the
  /// Timer/Manual Recording options hidden for the rest of the session
  /// with no way to recover short of logging out. Re-checking fresh every
  /// time there's no confirmed `true` yet means the very next check (next
  /// FAB open, next screen visit) picks up the fix immediately.
  static Future<bool> isAvailable() async {
    if (_available == true) {
      availableNotifier.value = true;
      return true;
    }
    try {
      final bool result;
      if (await FsmGateway.isPlanning()) {
        result = await PlanningFsmService.timesheetProjectId() != null;
      } else {
        final count = await OdooSessionManager.safeCallKwWithoutCompany({
          'model': 'ir.module.module',
          'method': 'search_count',
          'args': [
            [
              ['name', '=', 'hr_timesheet'],
              [
                'state',
                'in',
                ['installed', 'to upgrade'],
              ],
            ],
          ],
          'kwargs': {},
        });
        result = ((count as num?)?.toInt() ?? 0) > 0;
      }
      if (result) _available = true;
      availableNotifier.value = result;
      return result;
    } catch (_) {
      /// Fail-open: don't hide a working feature because of a transient
      /// network/RPC hiccup -- mirrors the same choice AppEntry's own
      /// module check makes for the identical situation. Not cached, so a
      /// real failure (as opposed to this blip) gets a fair re-check later.
      availableNotifier.value = true;
      return true;
    }
  }
}
