import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/model/project_item_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression tests for the pause/resume time accounting.
///
/// The bug: pausing folded the running segment into the accumulated total
/// but left the stopwatch holding that same value (Stopwatch.stop() keeps
/// elapsed), so the segment was counted twice — the displayed total jumped
/// the instant you hit pause, and resume baked the duplicate in permanently.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ProjectItem task() => ProjectItem(
        id: 1,
        name: 'Fix leak',
        projectName: 'Field Service',
        stageName: 'New',
      );

  /// Elapsed shouldn't move while paused, and must not jump at the moment
  /// of pausing.
  test('pausing does not inflate the elapsed time', () async {
    final provider = TimesheetProvider();
    provider.startGlobalTimer(task(), 10);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    final beforePause = provider.activeElapsed;

    provider.pauseGlobalTimer();
    final atPause = provider.activeElapsed;

    // The total may advance by the few ms between the two reads, but it must
    // not roughly double the way it did before the fix.
    expect(
      atPause.inMilliseconds,
      lessThan(beforePause.inMilliseconds + 100),
      reason: 'pause must not re-count the segment it just folded in',
    );

    // And it must stay frozen while paused.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(provider.activeElapsed, atPause,
        reason: 'a paused timer must not keep accruing time');

    provider.clearGlobalTimer();
    provider.dispose();
  });

  /// The reported scenario: resume, run a while, pause again.
  test('resume continues from the paused total instead of doubling it',
      () async {
    final provider = TimesheetProvider();
    provider.startGlobalTimer(task(), 10);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    provider.pauseGlobalTimer();
    final afterFirstPause = provider.activeElapsed;

    // Time spent paused must not be counted at all.
    await Future<void>.delayed(const Duration(milliseconds: 400));

    provider.resumeGlobalTimer();
    expect(
      provider.activeElapsed.inMilliseconds,
      lessThan(afterFirstPause.inMilliseconds + 100),
      reason: 'resume must not re-add the already-accumulated segment, and '
          'must not count the time spent paused',
    );

    await Future<void>.delayed(const Duration(milliseconds: 300));
    provider.pauseGlobalTimer();
    final afterSecondPause = provider.activeElapsed;

    // Two ~300ms running segments ≈ 600ms. The old double-counting produced
    // roughly 1200ms+ here, and it also wrongly swallowed the 400ms pause.
    expect(afterSecondPause.inMilliseconds, greaterThan(500));
    expect(
      afterSecondPause.inMilliseconds,
      lessThan(900),
      reason: 'total should be the sum of the running segments only',
    );

    provider.clearGlobalTimer();
    provider.dispose();
  });

  /// Repeated cycles previously compounded the error on every pause.
  test('repeated pause/resume cycles do not compound the total', () async {
    final provider = TimesheetProvider();
    provider.startGlobalTimer(task(), 10);

    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      provider.pauseGlobalTimer();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      provider.resumeGlobalTimer();
    }
    provider.pauseGlobalTimer();

    // Three ~200ms running segments ≈ 600ms. Before the fix each cycle added
    // its segment twice, landing near 2400ms+.
    expect(provider.activeElapsed.inMilliseconds, greaterThan(500));
    expect(provider.activeElapsed.inMilliseconds, lessThan(1000));

    provider.clearGlobalTimer();
    provider.dispose();
  });
}
