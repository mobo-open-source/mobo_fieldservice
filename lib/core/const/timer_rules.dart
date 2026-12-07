/// Odoo rejects a timesheet line with no time on it, and a timer that was
/// stopped almost immediately isn't worth losing -- so a timer that records
/// less than one minute is saved as exactly one minute. This is the single
/// place that rule lives; every timer save goes through [minimumTimesheet].
const Duration kMinTimesheetDuration = Duration(minutes: 1);

/// [recorded] if it is at least one minute, otherwise one minute.
Duration minimumTimesheet(Duration recorded) =>
    recorded < kMinTimesheetDuration ? kMinTimesheetDuration : recorded;
