/// Decides when a screen's data should be quietly re-read in the background.
///
/// Every bottom-nav screen sits in one IndexedStack and is built once, and
/// its provider lives for the whole session, so a first load used to be the
/// only load: anything changed on the Odoo side (web client, another device)
/// stayed invisible until the app's data was cleared. Providers call
/// [markFresh] whenever their data has just matched the server, and hand
/// their background re-read to [run], which makes sure it
///
///  * doesn't pile up (one at a time), and
///  * doesn't hammer the server when the user taps between tabs quickly
///    ([maxAge] -- only a debounce, kept short on purpose), and
///  * is retried on the next trigger if it failed (a failed attempt never
///    counts as fresh).
class SilentRefreshGate {
  /// Long enough to absorb rapid tab switching, short enough that coming back
  /// after adding a record in Odoo always finds it.
  static const Duration defaultMaxAge = Duration(seconds: 10);

  /// When the data last matched the server, or null if unknown.
  DateTime? _lastFresh;
  /// Whether a refresh started through [run] is currently in flight.
  bool _running = false;

  /// True while a background re-read started through [run] is in flight.
  bool get isRunning => _running;

  /// The data on screen just matched the server (a normal load, or a
  /// background refresh that succeeded).
  void markFresh() => _lastFresh = DateTime.now();

  /// Forget freshness -- call from `reset()` (logout / account or company
  /// switch) so nothing carried over from the previous session counts.
  void invalidate() => _lastFresh = null;

  /// Whether the data was marked fresh less than [maxAge] ago.
  bool isFresh(Duration maxAge) {
    final last = _lastFresh;
    return last != null && DateTime.now().difference(last) < maxAge;
  }

  /// Runs [job] unless one is already running or the data is still fresh.
  /// [job] returns true when it brought the screen up to date; only then is
  /// the data marked fresh.
  Future<void> run(
    Future<bool> Function() job, {
    Duration maxAge = defaultMaxAge,
  }) async {
    if (_running || isFresh(maxAge)) return;
    _running = true;
    try {
      if (await job()) markFresh();
    } catch (_) {
      // A background refresh must never surface an error to the user; what
      // is on screen is still the last good data.
    } finally {
      _running = false;
    }
  }
}
