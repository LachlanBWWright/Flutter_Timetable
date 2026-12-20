import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/active_journey/models.dart';
import 'package:lbww_flutter/active_journey/screen.dart';
import 'package:lbww_flutter/active_journey/session.dart';

import 'fixtures.dart';

void main() {
  testWidgets('on-board guidance reports when the destination is skipped', (
    tester,
  ) async {
    final journey = saved(destination: 'Gamma', origin: 'Alpha');
    final stops = [
      ...pattern().take(2),
      RunningStop(
        id: 'C',
        name: 'Gamma',
        sequence: 3,
        arrival: now.add(const Duration(minutes: 10)),
        skipped: true,
      ),
    ];
    final match = ActiveJourneyMatch(
      journey: journey,
      reverse: false,
      stops: stops,
    );
    final session = ActiveJourneySession(
      clock: () => now,
      resolve: (vehicle, _, checkedAt, _) async => RunningService(
        vehicle: vehicle,
        stops: stops,
        matches: [match],
        checkedAt: checkedAt,
      ),
      vehicles: (vehicle) async => [vehicle],
    );
    addTearDown(session.dispose);
    await session.selectVehicle(detected(), [journey]);
    await tester.pumpWidget(
      MaterialApp(
        home: ActiveJourneyScreen(journeys: [journey], session: session),
      ),
    );
    await tester.pumpAndSettle();

    final summary = find.byType(Card);
    expect(
      find.descendant(of: summary, matching: find.text('Next reported stop')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summary, matching: find.text('Beta')),
      findsOneWidget,
    );

    await tester.tap(find.text('Alpha → Gamma'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: summary, matching: find.text('Gamma')),
      findsOneWidget,
    );
    expect(find.text('Stop skipped'), findsOneWidget);
    expect(find.text('Get off at'), findsNothing);
    expect(find.textContaining(RegExp(r'^Arrival ')), findsNothing);
  });

  testWidgets(
    'on-board guidance labels a retained arrival after refresh fails',
    (tester) async {
      final journey = saved();
      var failRefresh = false;
      final session = ActiveJourneySession(
        clock: () => now,
        resolve: (vehicle, journeys, checkedAt, _) async {
          if (failRefresh) throw Exception('Feed unavailable');
          return running(vehicle, journeys, checkedAt);
        },
        vehicles: (vehicle) async => [vehicle],
      );
      addTearDown(session.dispose);
      await session.selectVehicle(detected(), [journey]);
      session.confirmJourney(session.service!.matches.single);
      await tester.pumpWidget(
        MaterialApp(
          home: ActiveJourneyScreen(journeys: [journey], session: session),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^Arrival ')), findsOneWidget);

      failRefresh = true;
      await session.refresh([journey]);
      await tester.pumpAndSettle();

      expect(find.textContaining('Last available arrival'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Arrival ')), findsNothing);
      expect(find.text('Next reported stop'), findsNothing);
    },
  );

  testWidgets(
    'partial stop and timing messages remain legible with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final stops = [
        const RunningStop(id: 'A', name: 'Alpha', sequence: 1),
        const RunningStop(id: 'B', name: 'Beta', sequence: 2),
        RunningStop(
          id: 'C',
          name: 'Gamma',
          sequence: 3,
          arrival: now.add(const Duration(minutes: 10)),
        ),
      ];
      final session = ActiveJourneySession(
        clock: () => now,
        resolve: (v, j, n, p) async => RunningService(
          vehicle: v,
          stops: stops,
          matches: [
            ActiveJourneyMatch(journey: j.single, reverse: false, stops: stops),
          ],
          checkedAt: n,
          partial: true,
        ),
        vehicles: (v) async => [v],
      );
      addTearDown(session.dispose);
      await session.selectVehicle(detected(), [saved()]);
      session.confirmJourney(session.service!.matches.single);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: ActiveJourneyScreen(journeys: [saved()], session: session),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Get off at'), findsOneWidget);
      expect(find.text('On board'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Next reported stop'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Next reported stop'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Arrival times are unavailable for some stops.'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Some stops or live updates'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
