import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/nsw/protobuf/gtfs-realtime/gtfs-realtime.pb.dart';
import 'package:lbww_flutter/services/realtime_service.dart';

const _regionalBusSources = {
  'centralwestandorana',
  'centralwestandorana2',
  'farwest',
  'newcastlehunter',
  'newenglandnorthwest',
  'northcoast',
  'northcoast2',
  'northcoast3',
  'riverinamurray',
  'riverinamurray2',
  'southeasttablelands',
  'southeasttablelands2',
  'sydneysurrounds',
};

http.Response _feedResponse(Uri uri) {
  final source = uri.pathSegments.last;
  final feed = FeedMessage(
    header: FeedHeader(gtfsRealtimeVersion: '2.0'),
    entity: [
      FeedEntity(
        id: source,
        vehicle: uri.pathSegments.contains('vehiclepos')
            ? VehiclePosition(vehicle: VehicleDescriptor(id: source))
            : null,
        tripUpdate: uri.pathSegments.contains('realtime')
            ? TripUpdate(trip: TripDescriptor(tripId: source))
            : null,
      ),
    ],
  );
  return http.Response.bytes(feed.writeToBuffer(), 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(RealtimeService.invalidateRealtimeCache);
  tearDown(RealtimeService.invalidateRealtimeCache);

  for (final (mode, sources, group, groupCount) in [
    (TransportMode.train, {'sydneytrains'}, null, 0),
    (TransportMode.bus, {'buses', ..._regionalBusSources}, 'regionBuses', 12),
    (TransportMode.ferry, {'sydneyferries', 'MFF'}, 'ferries', 2),
    (
      TransportMode.lightrail,
      {'cbdandsoutheast', 'innerwest', 'newcastle', 'parramatta'},
      'lightrail',
      4,
    ),
  ]) {
    test(
      '${mode.name} leg lookups only fetch its feeds and deduplicate overlaps',
      () async {
        final positionRequests = <String>{};
        final updateRequests = <String>{};
        final (positions, updates) = await http.runWithClient(
          () async => (
            await RealtimeService.getVehiclePositionsForModeSafe(mode),
            await RealtimeService.getTripUpdatesForModeSafe(mode),
          ),
          () => MockClient((request) async {
            final source = request.url.pathSegments.last;
            final isPosition = request.url.pathSegments.contains('vehiclepos');
            (isPosition ? positionRequests : updateRequests).add(source);
            if (source == 'farwest') {
              return http.Response('Feed unavailable', 404);
            }
            return _feedResponse(request.url);
          }),
        );

        expect(positionRequests, sources);
        expect(updateRequests, sources);
        final available = sources.difference({'farwest'});
        expect(
          positions.vehicles.map((value) => value.vehicle.id),
          unorderedEquals(available),
        );
        expect(
          updates.tripUpdates.map((value) => value.trip.tripId),
          unorderedEquals(available),
        );
        expect(positions.metadata.isPartial, mode == TransportMode.bus);
        expect(updates.metadata.isPartial, mode == TransportMode.bus);
        if (group != null) {
          expect(positions.breakdown[group], groupCount);
          expect(updates.breakdown[group], groupCount);
        }
      },
    );
  }

  test(
    'an unavailable Metro feed is distinguished from an empty successful feed',
    () async {
      final (positions, updates) = await http.runWithClient(
        () async => (
          await RealtimeService.getVehiclePositionsForModeSafe(
            TransportMode.metro,
          ),
          await RealtimeService.getTripUpdatesForModeSafe(TransportMode.metro),
        ),
        () => MockClient((request) async {
          if (request.url.pathSegments.contains('vehiclepos')) {
            return http.Response('Missing', 404);
          }
          final empty = FeedMessage(
            header: FeedHeader(gtfsRealtimeVersion: '2.0'),
          );
          return http.Response.bytes(empty.writeToBuffer(), 200);
        }),
      );
      expect(positions.vehicles, isEmpty);
      expect(positions.metadata.isUnavailable, isTrue);
      expect(updates.tripUpdates, isEmpty);
      expect(updates.metadata.isUnavailable, isFalse);
      expect(updates.metadata.fetchedAt, isNotNull);
    },
  );
}
