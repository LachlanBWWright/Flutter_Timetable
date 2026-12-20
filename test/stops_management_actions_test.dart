import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/services/new_trip_service.dart';
import 'package:lbww_flutter/services/stops_service.dart';
import 'package:lbww_flutter/widgets/stops/stops_management_widget.dart';

void main() {
  testWidgets('stop updates confirm, report progress, then reload counts', (
    tester,
  ) async {
    final updates = StreamController<StaticTransportUpdateProgress>.broadcast();
    addTearDown(() => unawaited(updates.close()));
    var starts = 0;
    var stops = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StopsManagementWidget(
              getTotalStopsCount: () async => stops,
              getStopsCountByEndpoint: () async => {
                TransportMode.train: {'sydneytrains': stops},
              },
              updateStaticData: () {
                starts++;
                return updates.stream;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openUpdate() async {
      await tester.tap(find.text('Update static transport data'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Update from API'), findsOneWidget);
    }

    await openUpdate();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(starts, 0);
    expect(find.text('Total Stops: 2'), findsOneWidget);

    await openUpdate();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(starts, 1);
    expect(find.text('Updating static transport data'), findsOneWidget);
    updates.add(
      const StaticTransportUpdateProgress(
        endpoint: StopsEndpoint.sydneytrains,
        stage: StaticTransportUpdateStage.complete,
        completed: 1,
        total: 2,
        message: 'Updated trains',
      ),
    );
    await tester.pump();
    expect(find.text('1/2: Updated trains'), findsOneWidget);

    stops = 9;
    unawaited(updates.close());
    await tester.pumpAndSettle();
    expect(find.text('Total Stops: 9'), findsOneWidget);
    expect(find.text('Updating static transport data'), findsNothing);
  });

  testWidgets('wiping cached stops needs confirmation and handles failures', (
    tester,
  ) async {
    var calls = 0;
    var stops = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StopsManagementWidget(
              getTotalStopsCount: () async => stops,
              getStopsCountByEndpoint: () async => {},
              wipeStopsData: () async {
                if (++calls == 1) throw Exception('Database busy');
                stops = 0;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openWipe() async {
      await tester.tap(find.text('Wipe All Stops Data'));
      await tester.pumpAndSettle();
      expect(find.text('Delete All'), findsOneWidget);
    }

    await openWipe();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);

    await openWipe();
    await tester.tap(find.text('Delete All'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Database busy'), findsWidgets);
    expect(find.text('Total Stops: 2'), findsOneWidget);

    await openWipe();
    await tester.tap(find.text('Delete All'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Total Stops: 0'), findsOneWidget);
  });
}
