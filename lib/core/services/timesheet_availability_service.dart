import '../const/required_modules.dart';
import 'package:flutter/foundation.dart';

import 'fsm_gateway.dart';
import 'module_probe.dart';

/// Whether logging time (by timer or manually) is available at all on the
/// connected server -- distinct from a specific task simply having no
/// entries yet.
///
/// False means the module timesheets need isn't installed
/// ([RequiredModules.forTimesheets]):
///  * Classic Odoo (17-19): `hr_timesheet`.
///  * Odoo 20 Planning: "Project Forecast - Field Service - Sale"
///    (`project_timesheet_forecast_field_service_sale`), which brings the
///    Field Service project the Timesheet screen lists.
class TimesheetAvailabilityService {
  const TimesheetAvailabilityService._();

  /// Names the module the connected Odoo version needs for timesheets:
  /// `hr_timesheet`, or on Odoo 20 Project Forecast - Field Service - Sale.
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

  /// Forget a confirmed "available" so the next [isAvailable] asks again
  /// (a module may have been installed or removed meanwhile), without
  /// showing the Timer/Manual options in between as [reset] does.
  static void forget() => _available = null;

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
      // Odoo 20 needs "Project Forecast - Field Service - Sale": the Field
      // Service project the Timesheet screen lists comes with it. Testing
      // for "some project to log on" instead let a database without it
      // list every timesheet the user had (Research & Development, ...).
      final module = RequiredModules.forTimesheets(
        await FsmGateway.isPlanning(),
      ).single;
      // For every user, not only administrators (see ModuleProbe).
      final result = await ModuleProbe.isInstalled(module.technical);
      if (result) _available = true;
      availableNotifier.value = result;
      return result;
    } catch (_) {
      // Fail-open: don't hide a working feature because of a transient
      // network/RPC hiccup -- mirrors the same choice AppEntry's own
      // module check makes for the identical situation. Not cached, so a
      // real failure (as opposed to this blip) gets a fair re-check later.
      availableNotifier.value = true;
      return true;
    }
  }
}
