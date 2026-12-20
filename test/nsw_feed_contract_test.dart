import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/nsw/adapters/tfnsw_transit_adapter.dart';
import 'package:lbww_flutter/nsw/fetch_data/timetable_data.dart';
import 'package:lbww_flutter/nsw/protobuf/gtfs-realtime/gtfs-realtime.pb.dart';
import 'package:lbww_flutter/services/realtime_service.dart';
import 'package:lbww_flutter/transit/transit.dart';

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

  for (final (feed, regionBuses, ferries) in [
    (
      'vehiclepos',
      RealtimeService.getRegionBusPositions,
      RealtimeService.getAllFerryPositions,
    ),
    (
      'realtime',
      RealtimeService.getRegionBusUpdates,
      RealtimeService.getAllFerryUpdates,
    ),
  ]) {
    test(
      '$feed groups preserve regional sources when one feed fails',
      () async {
        final requests = <String>[];
        final (buses, ferryFeeds) = await http.runWithClient(
          () async => (await regionBuses(), await ferries()),
          () => MockClient((request) async {
            requests.add(request.url.path);
            if (request.url.pathSegments.last == 'farwest') {
              return http.Response('Feed not found', 404);
            }
            return _feedResponse(request.url);
          }),
        );

        expect(
          requests,
          unorderedEquals([
            for (final source in _regionalBusSources)
              '/v1/gtfs/$feed/regionbuses/$source',
            '/v1/gtfs/$feed/ferries/sydneyferries',
            '/v1/gtfs/$feed/ferries/MFF',
          ]),
        );
        expect(buses.where((message) => message == null), hasLength(1));
        expect(
          buses.whereType<FeedMessage>().map(
            (message) => message.entity.single.id,
          ),
          unorderedEquals(_regionalBusSources.difference({'farwest'})),
        );
        expect(
          ferryFeeds.map((message) => message?.entity.single.id),
          unorderedEquals(['sydneyferries', 'MFF']),
        );
      },
    );
  }

  test(
    'realtime diagnostics isolate an unavailable Metro update feed',
    () async {
      final requests = <String>[];
      final summary = await http.runWithClient(
        RealtimeService.getRealtimeStatusSummary,
        () => MockClient((request) async {
          requests.add(request.url.path);
          if (request.url.path == '/v2/gtfs/realtime/metro') {
            return http.Response('Unavailable', 404);
          }
          return _feedResponse(request.url);
        }),
      );
      expect(summary.keys, unorderedEquals(TransportMode.values));
      for (final (version, source) in [
        ('v2', 'sydneytrains'),
        ('v2', 'metro'),
        ('v1', 'buses'),
        ('v1', 'lightrail/cbdandsoutheast'),
        ('v1', 'ferries/sydneyferries'),
      ]) {
        expect(
          requests,
          containsAll([
            '/$version/gtfs/vehiclepos/$source',
            '/$version/gtfs/realtime/$source',
          ]),
        );
      }
      expect(summary[TransportMode.metro], containsPair('vehicles', 1));
      expect(summary[TransportMode.metro], containsPair('updates', 0));
      expect(
        summary[TransportMode.metro]?['errors'],
        contains('Updates: no data returned'),
      );
      expect(summary[TransportMode.ferry], containsPair('updates', 1));
      expect(summary[TransportMode.ferry]?['errors'], isEmpty);
    },
  );

  test(
    'NSW realtime adapter maps typed stop and vehicle observations',
    () async {
      const repository = TfnswRealtimeRepository();
      const request = RealtimeRequest();
      final (updates, positions) = await http.runWithClient(
        () async => (
          await repository.getTripUpdates(request),
          await repository.getVehiclePositions(request),
        ),
        () => MockClient((request) async {
          final isTrain = request.url.pathSegments.last == 'sydneytrains';
          final feed = FeedMessage(
            header: FeedHeader(gtfsRealtimeVersion: '2.0'),
            entity: [
              if (isTrain && request.url.pathSegments.contains('realtime'))
                FeedEntity(
                  id: 'train-update',
                  tripUpdate: TripUpdate(
                    trip: TripDescriptor(tripId: 'trip-a'),
                    stopTimeUpdate: [
                      TripUpdate_StopTimeUpdate(
                        stopId: 'central',
                        departure: TripUpdate_StopTimeEvent(
                          time: Int64(1760000000),
                        ),
                        arrival: TripUpdate_StopTimeEvent(
                          time: Int64(1760000120),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isTrain && request.url.pathSegments.contains('vehiclepos'))
                FeedEntity(
                  id: 'train-position',
                  vehicle: VehiclePosition(
                    trip: TripDescriptor(tripId: 'trip-a'),
                    vehicle: VehicleDescriptor(id: 'set-7'),
                    position: Position(
                      latitude: -33.88,
                      longitude: 151.20,
                      bearing: 90,
                    ),
                  ),
                ),
            ],
          );
          return http.Response.bytes(feed.writeToBuffer(), 200);
        }),
      );

      final update = updates.items.single;
      expect(update.tripId, 'trip-a');
      expect(update.stop?.storageKey, 'nsw|tfnsw|realtime|central');
      expect(update.plannedTime?.millisecondsSinceEpoch, 1760000000000);
      expect(update.estimatedTime?.millisecondsSinceEpoch, 1760000120000);
      final position = positions.items.single;
      expect(position.id, 'set-7');
      expect(position.tripId, 'trip-a');
      expect(position.latitude, closeTo(-33.88, 0.001));
      expect(position.longitude, closeTo(151.20, 0.001));
      expect(position.bearing, 90);
      expect((await repository.getAlerts(request)).items, isEmpty);
    },
  );

  test(
    'legacy trip updates helpers request the specified API version',
    () async {
      final requests = <String>[];
      await http.runWithClient(
        () async {
          expect(
            await fetchGtfsRealtimeDataFromEndpointV1('/buses'),
            isNotNull,
          );
          expect(
            await fetchGtfsRealtimeDataFromEndpointV2('/sydneytrains'),
            isNotNull,
          );
          expect(await fetchMetroScheduleRealtime(), isNotNull);
        },
        () => MockClient((request) async {
          requests.add(request.url.path);
          return _feedResponse(request.url);
        }),
      );
      expect(requests, [
        '/v1/gtfs/realtime/buses',
        '/v2/gtfs/realtime/sydneytrains',
        '/v2/gtfs/realtime/metro',
      ]);
    },
  );
}
