import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/nsw/adapters/tfnsw_transit_adapter.dart';
import 'package:lbww_flutter/protobuf/gtfs-realtime/gtfs-realtime.pb.dart';
import 'package:lbww_flutter/transit/transit.dart';
import 'package:lbww_flutter/widgets/realtime_widgets.dart';

void main() {
  testWidgets(
    'realtime diagnostics report counts, then handle a provider change',
    (tester) async {
      final repository = _RealtimeDiagnostics();
      var services = _diagnosticServices(repository);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RealtimeInfoWidget(currentServices: () => services),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );

      repository.vehicles.complete(const [
        TransitVehicle(id: 'set-7'),
        TransitVehicle(id: 'set-8'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Fixture NSW'), findsOneWidget);
      for (final (label, count) in [
        ('Tracked vehicles', '2'),
        ('Trip updates', '1'),
        ('Alerts', '3'),
      ]) {
        final metric = find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first;
        expect(
          find.descendant(of: metric, matching: find.text(count)),
          findsOneWidget,
        );
      }

      services = _diagnosticServices(null);
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect(
        find.text('Realtime is unavailable for New South Wales.'),
        findsOneWidget,
      );
      expect(find.text('Tracked vehicles'), findsNothing);

      final broken = _RealtimeDiagnostics();
      services = _diagnosticServices(broken);
      await tester.tap(find.byIcon(Icons.refresh));
      broken.vehicles.completeError(StateError('Provider unavailable'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Provider unavailable'), findsOneWidget);
      expect(
        find.text('Realtime is unavailable for New South Wales.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'positions show vehicle, route, trip and location from the feed',
    (tester) async {
      final feed = FeedMessage(
        header: FeedHeader(gtfsRealtimeVersion: '2.0'),
        entity: [
          FeedEntity(
            id: 'vehicle-1',
            vehicle: VehiclePosition(
              vehicle: VehicleDescriptor(id: '123'),
              trip: TripDescriptor(routeId: 'T1', tripId: 'trip-1'),
              position: Position(latitude: -33.8688, longitude: 151.2093),
              timestamp: Int64(1700000000),
            ),
          ),
        ],
      );
      final firstLoad = Completer<FeedMessage?>();
      final requestedModes = <TransportMode>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TransportPositionsWidget(
              mode: TransportMode.train,
              displayName: 'Train',
              loadPositions: (mode) async {
                requestedModes.add(mode);
                return requestedModes.length == 1 ? firstLoad.future : feed;
              },
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );

      firstLoad.completeError(StateError('Feed unavailable'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Feed unavailable'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect(requestedModes, [TransportMode.train, TransportMode.train]);
      expect(find.textContaining('Feed unavailable'), findsNothing);
      expect(find.text('Train Positions'), findsOneWidget);
      expect(find.text('Vehicle 123'), findsOneWidget);
      expect(find.text('T1'), findsOneWidget);
      expect(find.text('Trip: trip-1'), findsOneWidget);
      expect(find.text('Position: -33.8688, 151.2093'), findsOneWidget);
      expect(find.textContaining('Updated:'), findsOneWidget);
    },
  );
}

TransitRegionServices _diagnosticServices(RealtimeRepository? realtime) =>
    TransitRegionServices(
      region: TransitRegion.nsw,
      provider: TransitProviderId.tfnsw,
      stops: const TfnswStopRepository(),
      attribution: const TransitProviderAttribution(
        provider: TransitProviderId.tfnsw,
        name: 'Fixture NSW',
        licenseName: 'Test',
        url: 'https://example.com',
      ),
      realtime: realtime,
    );

class _RealtimeDiagnostics implements RealtimeRepository {
  final vehicles = Completer<List<TransitVehicle>>();
  final _fetchedAt = DateTime.utc(2026, 11, 29);

  @override
  Future<RealtimeSnapshot<TransitVehicle>> getVehiclePositions(
    RealtimeRequest request,
  ) async =>
      RealtimeSnapshot(items: await vehicles.future, fetchedAt: _fetchedAt);

  @override
  Future<RealtimeSnapshot<TransitTripUpdate>> getTripUpdates(
    RealtimeRequest request,
  ) async => RealtimeSnapshot(
    items: const [TransitTripUpdate(tripId: 'trip-1')],
    fetchedAt: _fetchedAt,
  );

  @override
  Future<RealtimeSnapshot<TransitAlert>> getAlerts(
    RealtimeRequest request,
  ) async => RealtimeSnapshot(
    items: const [
      TransitAlert(id: 'a', title: 'Delay'),
      TransitAlert(id: 'b', title: 'Platform change'),
      TransitAlert(id: 'c', title: 'Trackwork'),
    ],
    fetchedAt: _fetchedAt,
  );
}
