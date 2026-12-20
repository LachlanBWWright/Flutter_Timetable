import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lbww_flutter/constants/transport_modes.dart';
import 'package:lbww_flutter/schema/database.dart' as db;
import 'package:lbww_flutter/transit/transit.dart';
import 'package:lbww_flutter/victoria/adapters/ptv_transit_adapter.dart';
import 'package:lbww_flutter/victoria/services/ptv_credentials.dart';
import 'package:lbww_flutter/victoria/services/ptv_signed_client.dart';
import 'package:lbww_flutter/victoria/services/ptv_timetable_client.dart';

TransitStopRef _ref(String source, String id) => TransitStopRef(
  region: TransitRegion.victoria,
  provider: TransitProviderId.ptv,
  sourceId: TransitSourceId(source),
  stopId: id,
);

http.Response _json(Map<String, Object?> data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  late db.AppDatabase database;
  late List<Uri> requests;
  late http.Response Function(Uri) respond;

  PtvStopRepository repository({bool configured = true}) {
    final client = MockClient((request) async {
      requests.add(request.url);
      return respond(request.url);
    });
    addTearDown(client.close);
    return PtvStopRepository(
      database: database,
      signedClient: PtvSignedClient(
        credentials: PtvCredentials(
          developerId: configured ? 'test-dev' : '',
          apiKey: configured ? 'test-key' : '',
        ),
        client: PtvTimetableV3.create(
          baseUrl: Uri.parse('https://ptv.example'),
          httpClient: client,
        ),
      ),
    );
  }

  setUp(() {
    database = db.AppDatabase.connect(NativeDatabase.memory());
    addTearDown(database.close);
    requests = [];
    respond = (uri) => throw StateError('Unexpected request to ${uri.path}');
  });

  test(
    'static lookup and search isolate endpoints without calling PTV',
    () async {
      await database.insertStop(
        db.StopsCompanion.insert(
          endpoint: 'ptv:static',
          stopId: '42',
          stopName: 'Central Station',
          stopCode: const Value('CEN'),
          platformCode: const Value('3'),
          stopDesc: const Value('Main entrance'),
          stopLat: const Value(-37.81),
          stopLon: const Value(144.96),
        ),
      );
      await database.insertStop(
        db.StopsCompanion.insert(
          endpoint: 'other',
          stopId: '42',
          stopName: 'Central Stop',
        ),
      );
      final stops = repository();
      final ref = _ref('ptv:static', '42');
      final stop = (await stops.getStop(ref))!;
      expect(stop.ref, ref);
      expect(
        (stop.name, stop.stopCode, stop.platformCode, stop.description),
        ('Central Station', 'CEN', '3', 'Main entrance'),
      );
      expect((stop.latitude, stop.longitude), (-37.81, 144.96));
      expect(await stops.getStop(_ref('ptv:static', 'missing')), isNull);
      expect(await stops.getStop(_ref('other', '42')), isNull);
      expect(
        await stops.searchStops(const StopSearchRequest(query: '  ')),
        isEmpty,
      );
      final results = await stops.searchStops(
        const StopSearchRequest(query: ' CENTRAL '),
      );
      expect(results.single.ref, ref);
      expect(requests, isEmpty);
    },
  );

  test('search falls back to signed PTV API and maps valid results', () async {
    respond = (_) => _json({
      'stops': [
        {
          'stop_id': 7,
          'route_type': 3,
          'stop_name': 'Town Hall',
          'stop_suburb': 'Melbourne',
          'stop_latitude': -37.81,
          'stop_longitude': 144.96,
          'stop_landmark': 'Swanston Street',
        },
        {'stop_name': 'Missing ID'},
        {'stop_id': 9},
        {'stop_id': 10},
      ],
    });
    final results = await repository().searchStops(
      const StopSearchRequest(query: 'Town Hall', limit: 3),
    );
    expect(results.map((stop) => stop.ref.stopId), ['7', '9']);
    expect(results.first.ref.sourceId.value, 'ptv:route_type:3');
    expect(results.first.mode, TransportMode.bus);
    expect(results.first.suburb, 'Melbourne');
    expect(results.first.description, 'Swanston Street');
    expect((results.first.latitude, results.first.longitude), (-37.81, 144.96));
    expect(results.last.name, 'PTV stop');
    final request = requests.single;
    expect(request.pathSegments, ['v3', 'search', 'Town Hall']);
    expect(request.queryParameters['devid'], 'test-dev');
    expect(request.queryParameters['signature'], matches(r'^[0-9A-F]{40}$'));
    expect(request.queryParameters['include_outlets'], 'false');
  });

  test('route-type stop lookup maps GPS and fallback fields', () async {
    respond = (_) => _json({
      'stop': {
        'station_description': 'Station concourse',
        'stop_location': {
          'gps': {'latitude': -37.82, 'longitude': 144.95},
        },
      },
    });
    final ref = _ref('ptv:route_type:0', '42');
    final stop = (await repository().getStop(ref))!;
    expect(stop.ref, ref);
    expect(
      (stop.name, stop.mode, stop.description),
      ('42', TransportMode.train, 'Station concourse'),
    );
    expect((stop.latitude, stop.longitude), (-37.82, 144.95));
    expect(requests.single.path, '/v3/stops/42/route_type/0');
    expect(
      requests.single.queryParameters,
      containsPair('stop_location', 'true'),
    );
  });

  test(
    'missing credentials still permit offline search and reject remote lookup',
    () async {
      final stops = repository(configured: false);
      expect(
        await stops.searchStops(const StopSearchRequest(query: 'missing')),
        isEmpty,
      );
      await expectLater(
        stops.getStop(_ref('ptv:route_type:0', '42')),
        throwsA(isA<InvalidCredentials>()),
      );
      expect(requests, isEmpty);
    },
  );

  test(
    'malformed stop identities do not call PTV and provider failures are typed',
    () async {
      final stops = repository();
      expect(await stops.getStop(_ref('ptv:route_type:x', '42')), isNull);
      expect(await stops.getStop(_ref('ptv:route_type:0', 'x')), isNull);
      expect(requests, isEmpty);

      respond = (_) => _json({});
      await expectLater(
        stops.getStop(_ref('ptv:route_type:0', '42')),
        throwsA(isA<ProviderUnavailable>()),
      );
      expect(
        await stops.searchStops(const StopSearchRequest(query: 'missing')),
        isEmpty,
      );
      respond = (_) => http.Response('', 503);
      await expectLater(
        stops.searchStops(const StopSearchRequest(query: 'missing')),
        throwsA(isA<ProviderUnavailable>()),
      );
    },
  );
}
