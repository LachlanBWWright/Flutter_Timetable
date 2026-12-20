import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/gtfs/stop.dart' as gtfs;
import 'package:lbww_flutter/nsw/wrappers/gtfs_endpoint_catalog.dart';
import 'package:lbww_flutter/schema/database.dart';
import 'package:lbww_flutter/services/stops_service.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = binding.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late AppDatabase database;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('nsw-feed-catalog-');
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    database = AppDatabase();
    StopsService.clearModeCache();
  });

  tearDownAll(() async {
    StopsService.clearModeCache();
    await database.close();
    await Future<void>.delayed(Duration.zero);
    messenger.setMockMethodCallHandler(pathProvider, null);
    await directory.delete(recursive: true);
  });

  test('stop storage preserves details, source isolation and mode cache invalidation', () async {
    gtfs.Stop stop(String id, String name) => gtfs.Stop(
      stopId: id,
      stopName: name,
      stopLat: -33.88,
      stopLon: 151.2,
      locationType: 0,
      wheelchairBoarding: 1,
      platformCode: '4',
      stopCode: '2000',
      stopDesc: 'Lift to platform',
    );
    await StopsService.storeStopsToDatabase([
      stop(' A ', 'Central train'),
      stop('A', 'Duplicate train'),
      stop(' ', 'Missing identifier'),
    ], StopsEndpoint.sydneytrains);
    await StopsService.storeStopsToDatabase([
      stop('B', 'Central bus'),
    ], StopsEndpoint.buses);

    final train = (await StopsService.getStopsForEndpoint(
      StopsEndpoint.sydneytrains,
    )).single;
    expect((train.stopId, train.stopName), ('A', 'Central train'));
    expect(
      (train.platformCode, train.stopCode, train.wheelchairBoarding),
      ('4', '2000', 1),
    );
    final both = await StopsService.getStopsForEndpoints([
      StopsEndpoint.buses,
      StopsEndpoint.sydneytrains,
      StopsEndpoint.buses,
    ]);
    expect(both.map((stop) => stop.stopId), ['B', 'A']);
    expect(
      (await StopsService.searchStops('TRAIN')).single.stopDesc,
      'Lift to platform',
    );
    expect(await StopsService.getTotalStopsCount(), 2);
    expect(await StopsService.getStopsCountByEndpoint(), {
      TransportMode.train: {'sydneytrains': 1},
      TransportMode.bus: {'buses': 1},
    });
    expect(await StopsService.getModeForStopId('A'), TransportMode.train);
    expect(await StopsService.getModeForStopId('A'), TransportMode.train);
    expect(
      await StopsService.resolveModeForStopId(
        'A',
        preferredMode: TransportMode.metro,
      ),
      TransportMode.metro,
    );

    await StopsService.wipeAllStopsData();
    expect(await StopsService.getTotalStopsCount(), 0);
    expect(await StopsService.getModeForStopId('A'), isNull);
  });

  test(
    'every NSW stop catalog source loads and caches its own schedule',
    () async {
      final requests = <String>[];
      await http.runWithClient(
        () async {
          for (final endpoint in StopsEndpoint.values) {
            final version = endpoint == StopsEndpoint.metro ? 'v2' : 'v1';
            final before = requests.length;
            final feed = await endpoint.fetchGtfsData();
            expect(requests.skip(before), [
              '/$version/gtfs/schedule${endpoint.path}',
            ]);
            expect(feed?.stops.single.stopName, endpoint.path);

            final cached = await endpoint.fetchGtfsData();
            expect(cached?.stops.single.stopName, endpoint.path);
            expect(requests, hasLength(before + 1));
          }
        },
        () => MockClient((request) async {
          requests.add(request.url.path);
          final endpoint = '/${request.url.pathSegments.skip(3).join('/')}';
          return http.Response.bytes(_schedule(endpoint), 200);
        }),
      );
      expect(requests.toSet(), hasLength(StopsEndpoint.values.length));
    },
  );
}

List<int> _schedule(String stopName) {
  final files = {
    'stops.txt':
        'stop_id,stop_name,stop_lat,stop_lon\nA,$stopName,-33.88,151.2\n',
    'routes.txt': 'route_id,route_short_name,route_type\nR,Route,3\n',
    'trips.txt': 'route_id,service_id,trip_id\nR,S,T\n',
    'calendar_dates.txt': 'service_id,date,exception_type\nS,20261020,1\n',
    'stop_times.txt': 'trip_id,arrival_time,departure_time,stop_id,stop_sequence\nT,10:00:00,10:00:00,A,1\n',
  };
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, utf8.encode(entry.value)));
  }
  return ZipEncoder().encode(archive);
}
