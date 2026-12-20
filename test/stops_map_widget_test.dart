import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/gtfs/stop.dart';
import 'package:lbww_flutter/nsw/wrappers/station_loader_impl.dart';
import 'package:lbww_flutter/schema/database.dart' as db;
import 'package:lbww_flutter/services/stops_service.dart';
import 'package:lbww_flutter/widgets/stops_map_widget.dart';

Stop _stop(String id, {double latitude = -33.8688}) => Stop(
  stopId: id,
  stopName: 'Central',
  stopLat: latitude,
  stopLon: 151.2093,
  locationType: 0,
  wheelchairBoarding: 0,
  platformCode: '2',
);

db.StopsCompanion _catalogStop(
  String id, {
  StopsEndpoint endpoint = StopsEndpoint.sydneytrains,
  String? parent,
  double? latitude = -33.87,
}) => db.StopsCompanion.insert(
  endpoint: endpoint.key,
  stopId: id,
  stopName: id,
  stopLat: Value(latitude),
  stopLon: const Value(151.21),
  parentStation: Value(parent),
  platformCode: const Value('4'),
);

class _MapLocation extends GeolocatorPlatform {
  final position = Completer<Position>();

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      position.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late db.AppDatabase database;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    directory = Directory.systemTemp.createTempSync('stops-map-test');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    database = db.AppDatabase();
    await database.customSelect('SELECT 1').get();
  });

  setUp(() async {
    clearStationCache();
    await database.delete(database.stops).go();
  });

  tearDownAll(() async {
    clearStationCache();
    await database.close();
    // Closing the singleton creates its replacement executor, which resolves
    // the database directory asynchronously.
    await directory.delete(recursive: true);
  });

  testWidgets('station cache reloads empty results and invalidated endpoints', (
    tester,
  ) async {
    await tester.runAsync(() async {
      const mode = TransportMode.train;
      expect(await loadStationsFromDbForMode(mode), isEmpty);
      await database.insertStop(_catalogStop('Central', latitude: null));
      await database.insertStop(_catalogStop('Platform 4', parent: 'Central'));

      final initial = await loadStationsFromDbForMode(mode);
      expect(initial.map((station) => station.id), ['Central']);
      expect(initial.single.latitude, isNull);
      expect(initial.single.longitude, 151.21);
      expect(initial.single.platformCode, '4');

      await database.insertStop(_catalogStop('Town Hall'));
      invalidateStationCacheForEndpoint(StopsEndpoint.metro);
      expect(await loadStationsFromDbForMode(mode), same(initial));
      invalidateStationCacheForEndpoint(StopsEndpoint.sydneytrains);
      final refreshed = await loadStationsFromDbForMode(mode);
      expect(
        refreshed.map((station) => station.id),
        unorderedEquals(['Central', 'Town Hall']),
      );
      clearStationCache();
      expect(await loadStationsFromDbForMode(mode), isNot(same(refreshed)));
    });
  });

  testWidgets(
    'local stops render before GPS and late GPS respects camera movement',
    (tester) async {
      final original = GeolocatorPlatform.instance;
      final location = _MapLocation();
      GeolocatorPlatform.instance = location;
      addTearDown(() => GeolocatorPlatform.instance = original);

      await tester.runAsync(() async {
        await database.insertStop(_catalogStop('Central'));
        await database.insertStop(_catalogStop('Town Hall', latitude: -33.88));
        await database.insertStop(_catalogStop('Platform', parent: 'Central'));
        await database.insertStop(
          _catalogStop('Metro', endpoint: StopsEndpoint.metro),
        );
      });
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: StopsMapWidget(
              transportMode: TransportMode.train,
              modeDisplayName: 'Train',
              endpoints: const [StopsEndpoint.sydneytrains],
              showTileLayer: false,
              onStopSelected: (_, _) {},
            ),
          ),
        );
        for (
          var i = 0;
          i < 50 && find.byType(FlutterMap).evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(location.position.isCompleted, isFalse);
      final controller = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(controller.camera.center.latitude, closeTo(-33.875, 0.005));
      expect(find.byIcon(Icons.directions_train), findsNWidgets(2));

      // A user pan before GPS resolves must not be replaced by the GPS camera.
      final center = controller.camera.center;
      await tester.drag(find.byType(FlutterMap), const Offset(100, 50));
      await tester.pumpAndSettle();
      final moved = controller.camera.center;
      expect(moved, isNot(center));

      location.position.complete(
        Position(
          latitude: -34,
          longitude: 151,
          timestamp: DateTime.utc(2026),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.camera.center, moved);
    },
  );

  testWidgets('changing the stop filter updates the map and selects a stop', (
    tester,
  ) async {
    final stops = [_stop('central'), _stop('invalid', latitude: 0)];
    final events = <String>[];

    Future<void> showMap(Set<String> allowed) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StopsMapWidget(
              transportMode: TransportMode.train,
              modeDisplayName: 'Train',
              embedded: true,
              skipInitialLoad: true,
              showTileLayer: false,
              initialStops: stops,
              allowedStopIds: allowed,
              onStopSelected: (name, id) => events.add('$name $id'),
              onClose: () => events.add('closed'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showMap({'invalid'});
    expect(find.text('No train stops found'), findsOneWidget);

    await showMap({'central', 'invalid'});
    await tester.tap(find.byIcon(Icons.directions_train));
    await tester.pumpAndSettle();
    expect(find.text('Central'), findsOneWidget);
    expect(find.text('Platform: 2'), findsOneWidget);

    await tester.tap(find.text('Select Stop'));
    await tester.pumpAndSettle();
    expect(events, ['Central central', 'closed']);
    expect(find.text('Select Stop'), findsNothing);
  });

  testWidgets('bus markers appear after zooming into the viewport', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StopsMapWidget(
          transportMode: TransportMode.bus,
          modeDisplayName: 'Bus',
          onStopSelected: (_, _) {},
          skipInitialLoad: true,
          showTileLayer: false,
          initialStops: [_stop('central')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bus Stops Map'), findsOneWidget);
    expect(find.text('Zoom In to View Stops'), findsOneWidget);
    expect(find.byIcon(Icons.directions_bus), findsNothing);

    final controller = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!;
    controller.move(controller.camera.center, 16);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(find.text('Zoom In to View Stops'), findsNothing);
    expect(find.byIcon(Icons.directions_bus), findsOneWidget);
  });
}
