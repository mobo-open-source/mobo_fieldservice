import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/utils/silent_refresh_gate.dart';

void main() {
  late SilentRefreshGate gate;
  setUp(() => gate = SilentRefreshGate());

  test('runs when the data was never marked fresh', () async {
    var ran = 0;
    await gate.run(() async {
      ran++;
      return true;
    });
    expect(ran, 1);
  });

  test('a successful run counts as fresh, so the next one is debounced',
      () async {
    var ran = 0;
    Future<bool> job() async {
      ran++;
      return true;
    }

    await gate.run(job);
    await gate.run(job);
    expect(ran, 1);
    expect(gate.isFresh(SilentRefreshGate.defaultMaxAge), isTrue);
  });

  test('maxAge of zero always runs', () async {
    var ran = 0;
    Future<bool> job() async {
      ran++;
      return true;
    }

    await gate.run(job, maxAge: Duration.zero);
    await gate.run(job, maxAge: Duration.zero);
    expect(ran, 2);
  });

  test('a run that reports failure is NOT fresh -- the next trigger retries',
      () async {
    var ran = 0;
    Future<bool> job() async {
      ran++;
      return false;
    }

    await gate.run(job);
    await gate.run(job);
    expect(ran, 2);
    expect(gate.isFresh(SilentRefreshGate.defaultMaxAge), isFalse);
  });

  test('a job that throws is swallowed, not fresh, and does not wedge the gate',
      () async {
    var ran = 0;
    await gate.run(() async {
      ran++;
      throw StateError('502');
    });
    expect(gate.isRunning, isFalse);
    await gate.run(() async {
      ran++;
      return true;
    });
    expect(ran, 2);
  });

  test('overlapping runs execute once', () async {
    var ran = 0;
    final release = Completer<void>();
    Future<bool> slow() async {
      ran++;
      await release.future;
      return true;
    }

    final a = gate.run(slow, maxAge: Duration.zero);
    final b = gate.run(slow, maxAge: Duration.zero);
    expect(gate.isRunning, isTrue);
    release.complete();
    await Future.wait([a, b]);
    expect(ran, 1);
    expect(gate.isRunning, isFalse);
  });

  test('markFresh (a normal load) debounces a following background run',
      () async {
    gate.markFresh();
    var ran = 0;
    await gate.run(() async {
      ran++;
      return true;
    });
    expect(ran, 0);
  });

  test('invalidate forgets freshness (logout / company switch)', () async {
    gate.markFresh();
    gate.invalidate();
    var ran = 0;
    await gate.run(() async {
      ran++;
      return true;
    });
    expect(ran, 1);
  });
}
