import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/transit/domain/transit_cancellation.dart';
import 'package:lbww_flutter/transit/errors/transit_failure.dart';

void main() {
  test('token cancellation observes a failing upstream cleanup once', () async {
    final received = <Object>[];
    final unhandled = <Object>[];
    final done = Completer<void>();
    var cleanupCalls = 0;

    runZonedGuarded(() {
      final cancellation = TransitCancellation();
      final source = StreamController<int>(
        onCancel: () async {
          cleanupCalls++;
          throw StateError('cleanup failed');
        },
      );
      cancellation
          .bind(source.stream)
          .listen((_) {}, onError: received.add, onDone: done.complete);
      cancellation.cancel();
    }, (error, _) => unhandled.add(error));

    await done.future;
    await Future<void>.delayed(Duration.zero);
    expect(received, [isA<TransitOperationCancelled>()]);
    expect(cleanupCalls, 1);
    expect(unhandled, isEmpty);
  });

  test(
    'subscription cancellation returns the upstream cleanup failure',
    () async {
      final failure = StateError('cleanup failed');
      final source = StreamController<int>(onCancel: () async => throw failure);
      final subscription = TransitCancellation()
          .bind(source.stream)
          .listen((_) {});

      await expectLater(subscription.cancel(), throwsA(same(failure)));
    },
  );
}
