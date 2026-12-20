import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/schema/database.dart' show Journey;
import 'package:lbww_flutter/services/debug_service.dart';
import 'package:lbww_flutter/services/transport_api_service.dart';
import 'package:lbww_flutter/services/trip_cache_service.dart';
import 'package:lbww_flutter/transit/transit.dart';
import 'package:lbww_flutter/trip.dart';

const _trip = Journey(
  id: 1,
  origin: 'Woodford',
  originId: 'nsw|tfnsw|sydneytrains|woodford',
  destination: 'Central',
  destinationId: 'nsw|tfnsw|sydneytrains|central',
  tripType: 'direct',
  isPinned: false,
);

Future<void> _openOptions(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Journey options'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, Finder field, String option) async {
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('journey options apply, retain and reset rider preferences', (
    tester,
  ) async {
    final requests = <JourneyPlanRequest>[];
    final cacheCalls = <(String, String, bool)>[];
    final now = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        home: TripScreen(
          trip: _trip,
          skipInitialLoad: true,
          regionalPlanLoader: (request) async {
            requests.add(request);
            return const JourneyPlan(journeys: []);
          },
          cacheLoader:
              ({
                required originId,
                required destinationId,
                required forceRefresh,
              }) async {
                cacheCalls.add((originId, destinationId, forceRefresh));
                return TripCacheSnapshot(
                  response: GetTripsResponse(
                    tripJourneys: const [],
                    systemMessages: const SystemMessages(),
                    version: 'fixture',
                    rawJson: const {'fixture': 'reset-result'},
                  ),
                  fetchedAt: now,
                  isFresh: true,
                );
              },
        ),
      ),
    );

    await _openOptions(tester);
    await tester.tap(find.text('Arrive by'));
    await tester.tap(find.byIcon(Icons.schedule));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await _choose(
      tester,
      find.byType(DropdownButtonFormField<TransitAccessibility>),
      'Confirmed step-free only',
    );
    await _choose(
      tester,
      find.byType(DropdownButtonFormField<int>),
      '10 minutes',
    );
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    final request = requests.single;
    expect(request.origin.stopId, 'woodford');
    expect(request.destination.stopId, 'central');
    expect(request.arrivalBased, isTrue);
    expect(request.when, isNotNull);
    expect(request.accessibility, TransitAccessibility.stepFreeOnly);
    expect(request.walkingLimit, const Duration(minutes: 10));
    expect(cacheCalls, isEmpty);

    await _openOptions(tester);
    expect(find.text('Confirmed step-free only'), findsOneWidget);
    expect(find.text('10 minutes'), findsOneWidget);
    await tester.tap(find.text('Arrive by'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));

    await _openOptions(tester);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    final originalDebug = DebugService.showDebugData.value;
    addTearDown(() => DebugService.showDebugData.value = originalDebug);
    DebugService.showDebugData.value = true;
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(cacheCalls, [('woodford', 'central', false)]);
    expect(find.textContaining('reset-result'), findsOneWidget);

    await _openOptions(tester);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(find.text('No limit'), findsOneWidget);
    expect(find.text('Any service'), findsOneWidget);
  });

  testWidgets('a loading trip can be cancelled and retried after a failure', (
    tester,
  ) async {
    final requests = <JourneyPlanRequest>[];
    await tester.pumpWidget(
      MaterialApp(
        home: TripScreen(
          trip: _trip,
          skipInitialLoad: true,
          regionalPlanLoader: (request) async {
            requests.add(request);
            if (requests.length == 1) {
              await request.cancellation!.whenCancelled;
              request.cancellation!.throwIfCancelled();
            }
            if (requests.length == 2) {
              throw const ProviderUnavailable(message: 'Timetable unavailable');
            }
            return const JourneyPlan(journeys: []);
          },
        ),
      ),
    );

    await _openOptions(tester);
    await tester.tap(find.text('Apply'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests.first.cancellation!.isCancelled, isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    final refresh = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator),
    );
    await refresh.onRefresh();
    await tester.pumpAndSettle();
    expect(find.textContaining('Timetable unavailable'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(3));
    expect(
      find.text('No trips found from Woodford to Central.'),
      findsOneWidget,
    );
  });
}
