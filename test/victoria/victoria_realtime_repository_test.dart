import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/protobuf/gtfs-realtime/gtfs-realtime.pb.dart';
import 'package:lbww_flutter/transit/transit.dart';
import 'package:lbww_flutter/victoria/adapters/ptv_transit_adapter.dart';

http.Response _response(List<FeedEntity> entities, String fetchedAt) {
  final message = FeedMessage(
    header: FeedHeader(gtfsRealtimeVersion: '2.0'),
    entity: entities,
  );
  return http.Response.bytes(
    message.writeToBuffer(),
    200,
    headers: {'x-transit-fetched-at': fetchedAt},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const repository = VictoriaRealtimeRepository();

  test(
    'static timetable updates retain their stop identity when a mode fails',
    () async {
      final paths = <String>[];
      final result = await http.runWithClient(
        () => repository.getTripUpdates(
          const RealtimeRequest(sourceId: TransitSourceId('ptv:static')),
        ),
        () => MockClient((request) async {
          final mode = request.url.pathSegments
              .where((segment) => segment.isNotEmpty)
              .toList()
              .reversed
              .elementAt(1);
          paths.add(mode);
          if (mode == 'bus' || mode == 'vline') {
            return http.Response('Unavailable', 404);
          }
          return _response([
            FeedEntity(
              id: mode,
              tripUpdate: TripUpdate(
                trip: TripDescriptor(tripId: '$mode-trip'),
                stopTimeUpdate: [
                  TripUpdate_StopTimeUpdate(
                    stopId: '$mode-stop',
                    stopSequence: 3,
                    departure: TripUpdate_StopTimeEvent(
                      time: Int64(1760000000),
                    ),
                  ),
                ],
              ),
            ),
          ], mode == 'metro' ? '2026-11-29T10:00:00Z' : '2026-11-29T10:02:00Z');
        }),
      );

      expect(paths, unorderedEquals(['metro', 'tram', 'bus', 'vline']));
      expect(result.isStale, isTrue);
      expect(result.fetchedAt, DateTime.utc(2026, 11, 29, 10));
      expect(
        result.items.map((item) => item.tripId),
        unorderedEquals(['metro-trip', 'tram-trip']),
      );
      for (final update in result.items) {
        expect(update.sourceId?.value, 'ptv:static');
        expect(update.stop?.sourceId.value, 'ptv:static');
        expect(update.stop?.region, TransitRegion.victoria);
        expect(update.stopSequence, 3);
        expect(
          update.estimatedDepartureTime?.millisecondsSinceEpoch,
          1760000000000,
        );
      }
    },
  );

  test(
    'missing Victoria realtime sources are distinguished from no alerts',
    () async {
      await http.runWithClient(() async {
        final bus = await repository.getAlerts(
          const RealtimeRequest(sourceId: TransitSourceId('ptv:bus')),
        );
        expect(bus.items, isEmpty);
        await expectLater(
          repository.getAlerts(
            const RealtimeRequest(sourceId: TransitSourceId('ptv:missing')),
          ),
          throwsA(isA<UnsupportedCapability>()),
        );
        await expectLater(
          repository.getTripUpdates(
            const RealtimeRequest(sourceId: TransitSourceId('ptv:static')),
          ),
          throwsA(isA<ProviderUnavailable>()),
        );
      }, () => MockClient((_) async => http.Response('Unavailable', 404)));
    },
  );

  test(
    'alert translations and optional vehicle bearings survive decoding',
    () async {
      await http.runWithClient(
        () async {
          final alerts = await repository.getAlerts(const RealtimeRequest());
          expect(alerts.items.map((item) => (item.title, item.description)), [
            ('Service change', 'Use replacement buses'),
            ('Alert', null),
          ]);
          final vehicles = await repository.getVehiclePositions(
            const RealtimeRequest(),
          );
          expect(vehicles.items.map((item) => (item.id, item.bearing)), [
            ('set-1', 90),
            ('set-2', null),
          ]);
        },
        () => MockClient((request) async {
          final alerts = request.url.path.contains('service-alerts');
          return _response(
            alerts
                ? [
                    FeedEntity(
                      id: 'one',
                      alert: Alert(
                        headerText: TranslatedString(
                          translation: [
                            TranslatedString_Translation(
                              text: 'Service change',
                            ),
                          ],
                        ),
                        descriptionText: TranslatedString(
                          translation: [
                            TranslatedString_Translation(
                              text: 'Use replacement buses',
                            ),
                          ],
                        ),
                      ),
                    ),
                    FeedEntity(id: 'two', alert: Alert()),
                  ]
                : [
                    for (var number = 1; number <= 2; number++)
                      FeedEntity(
                        id: 'vehicle-$number',
                        vehicle: VehiclePosition(
                          vehicle: VehicleDescriptor(id: 'set-$number'),
                          trip: TripDescriptor(tripId: 'trip-$number'),
                          position: Position(
                            latitude: -37.8,
                            longitude: 144.9,
                            bearing: number == 1 ? 90 : null,
                          ),
                        ),
                      ),
                  ],
            '2026-11-29T10:00:00Z',
          );
        }),
      );
    },
  );
}
